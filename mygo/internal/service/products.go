package service

import (
	"encoding/base64"
	"strings"

	"cadence/internal/domain"
	"cadence/internal/store"
)

// Products (SPU -> Colorway/Variant SKU)

type SaveProductRequest struct {
	Product domain.Product `json:"product"`
	IsNew   bool           `json:"isNew"`
}

type SaveProductResponse struct {
	Snapshot domain.Snapshot `json:"snapshot"`
	Product  domain.Product  `json:"product"`
}

func (s *CadenceService) SaveProduct(req SaveProductRequest) (SaveProductResponse, error) {
	saved, err := s.DB.SaveProduct(req.Product, req.IsNew)
	if err != nil {
		return SaveProductResponse{}, err
	}
	s.notifyChanged()
	snap, err := s.DB.Snapshot()
	if err != nil {
		return SaveProductResponse{}, err
	}
	return SaveProductResponse{Snapshot: snap, Product: saved}, nil
}

func (s *CadenceService) ArchiveProduct(productID string, archived bool) (domain.Snapshot, error) {
	if err := s.DB.ArchiveProduct(productID, archived); err != nil {
		return domain.Snapshot{}, err
	}
	s.notifyChanged()
	return s.DB.Snapshot()
}

func (s *CadenceService) SetProductStarred(productID string, starred bool) (domain.Snapshot, error) {
	if err := s.DB.SetProductStarred(productID, starred); err != nil {
		return domain.Snapshot{}, err
	}
	s.notifyChanged()
	return s.DB.Snapshot()
}

type BatchUpdateProductsRequest struct {
	ProductIDs []string `json:"productIDs"`
	Category   *string  `json:"category,omitempty"`
	AddTag     *string  `json:"addTag,omitempty"`
	Starred    *bool    `json:"starred,omitempty"`
	Archived   *bool    `json:"archived,omitempty"`
}

func (s *CadenceService) BatchUpdateProducts(req BatchUpdateProductsRequest) (domain.Snapshot, error) {
	if err := s.DB.BatchUpdateProducts(store.BatchUpdateProductsRequest{
		ProductIDs: req.ProductIDs,
		Category:   req.Category,
		AddTag:     req.AddTag,
		Starred:    req.Starred,
		Archived:   req.Archived,
	}); err != nil {
		return domain.Snapshot{}, err
	}
	s.notifyChanged()
	return s.DB.Snapshot()
}

func (s *CadenceService) DeleteProduct(productID string) (domain.Snapshot, error) {
	if err := s.DB.DeleteProduct(productID); err != nil {
		return domain.Snapshot{}, err
	}
	s.notifyChanged()
	return s.DB.Snapshot()
}

type SaveProductVariantRequest struct {
	Variant  domain.ProductVariant `json:"variant"`
	Deleting bool                  `json:"deleting"`
}

type SaveProductVariantResponse struct {
	Snapshot domain.Snapshot       `json:"snapshot"`
	Variant  domain.ProductVariant `json:"variant"`
}

func (s *CadenceService) SaveProductVariant(req SaveProductVariantRequest) (SaveProductVariantResponse, error) {
	saved, err := s.DB.SaveProductVariant(req.Variant, req.Deleting)
	if err != nil {
		return SaveProductVariantResponse{}, err
	}
	s.notifyChanged()
	snap, err := s.DB.Snapshot()
	if err != nil {
		return SaveProductVariantResponse{}, err
	}
	return SaveProductVariantResponse{Snapshot: snap, Variant: saved}, nil
}

type ReorderProductVariantsRequest struct {
	ProductID  string   `json:"productID"`
	OrderedIDs []string `json:"orderedIDs"`
}

func (s *CadenceService) ReorderProductVariants(req ReorderProductVariantsRequest) (domain.Snapshot, error) {
	if err := s.DB.ReorderProductVariants(req.ProductID, req.OrderedIDs); err != nil {
		return domain.Snapshot{}, err
	}
	s.notifyChanged()
	return s.DB.Snapshot()
}

type UploadProductImageRequest struct {
	ProductID    string  `json:"productID"`
	VariantID    *string `json:"variantID,omitempty"`
	FileName     string  `json:"fileName"`
	MimeType     string  `json:"mimeType"`
	Caption      string  `json:"caption"`
	IsCover      bool    `json:"isCover"`
	ThumbDataURL string  `json:"thumbDataURL"`
	DataBase64   string  `json:"dataBase64"`
}

type UploadProductImageResponse struct {
	Snapshot domain.Snapshot     `json:"snapshot"`
	Image    domain.ProductImage `json:"image"`
}

func (s *CadenceService) UploadProductImage(req UploadProductImageRequest) (UploadProductImageResponse, error) {
	var raw []byte
	if b64 := strings.TrimSpace(req.DataBase64); b64 != "" {
		// Strip optional data URL prefix if caller passed one
		if idx := strings.Index(b64, ","); idx >= 0 && strings.HasPrefix(b64[:idx], "data:") {
			b64 = b64[idx+1:]
		}
		decoded, err := base64.StdEncoding.DecodeString(b64)
		if err != nil {
			return UploadProductImageResponse{}, domain.Err("图片编码格式无效。")
		}
		raw = decoded
	}
	img := domain.ProductImage{
		ProductID:    req.ProductID,
		VariantID:    req.VariantID,
		FileName:     req.FileName,
		MimeType:     req.MimeType,
		Caption:      req.Caption,
		IsCover:      req.IsCover,
		ThumbDataURL: req.ThumbDataURL,
	}
	saved, err := s.DB.UploadProductImage(img, raw)
	if err != nil {
		return UploadProductImageResponse{}, err
	}
	s.notifyChanged()
	snap, err := s.DB.Snapshot()
	if err != nil {
		return UploadProductImageResponse{}, err
	}
	return UploadProductImageResponse{Snapshot: snap, Image: saved}, nil
}

type UpdateProductImageRequest struct {
	ImageID  string  `json:"imageID"`
	Caption  *string `json:"caption,omitempty"`
	IsCover  *bool   `json:"isCover,omitempty"`
	Deleting bool    `json:"deleting"`
}

func (s *CadenceService) UpdateProductImage(req UpdateProductImageRequest) (domain.Snapshot, error) {
	if err := s.DB.UpdateProductImage(req.ImageID, req.Caption, req.IsCover, req.Deleting); err != nil {
		return domain.Snapshot{}, err
	}
	s.notifyChanged()
	return s.DB.Snapshot()
}

func (s *CadenceService) GetProductImage(imageID string) (domain.ProductImagePayload, error) {
	return s.DB.GetProductImage(imageID)
}

type LinkProductCardRequest struct {
	ProductID string  `json:"productID"`
	VariantID *string `json:"variantID,omitempty"`
	CardID    string  `json:"cardID"`
	Remove    bool    `json:"remove"`
}

func (s *CadenceService) LinkProductCard(req LinkProductCardRequest) (domain.Snapshot, error) {
	if err := s.DB.LinkProductCard(req.ProductID, req.VariantID, req.CardID, req.Remove); err != nil {
		return domain.Snapshot{}, err
	}
	s.notifyChanged()
	return s.DB.Snapshot()
}

type BindOrderItemProductRequest struct {
	OrderID   string  `json:"orderID"`
	ItemID    string  `json:"itemID"`
	ProductID *string `json:"productID,omitempty"`
	VariantID *string `json:"variantID,omitempty"`
}

func (s *CadenceService) BindOrderItemProduct(req BindOrderItemProductRequest) (domain.Snapshot, error) {
	if err := s.DB.BindOrderItemProduct(req.OrderID, req.ItemID, req.ProductID, req.VariantID); err != nil {
		return domain.Snapshot{}, err
	}
	s.notifyChanged()
	return s.DB.Snapshot()
}

type ExtractProductsResponse struct {
	Snapshot        domain.Snapshot `json:"snapshot"`
	CreatedProducts int             `json:"createdProducts"`
	CreatedVariants int             `json:"createdVariants"`
	BoundItems      int             `json:"boundItems"`
}

func (s *CadenceService) ExtractProductsFromOrders() (ExtractProductsResponse, error) {
	cp, cv, bi, err := s.DB.ExtractProductsFromOrders()
	if err != nil {
		return ExtractProductsResponse{}, err
	}
	if cp > 0 || cv > 0 || bi > 0 {
		s.notifyChanged()
	}
	snap, err := s.DB.Snapshot()
	if err != nil {
		return ExtractProductsResponse{}, err
	}
	return ExtractProductsResponse{
		Snapshot:        snap,
		CreatedProducts: cp,
		CreatedVariants: cv,
		BoundItems:      bi,
	}, nil
}

type MergeProductsRequest struct {
	SourceID string `json:"sourceID"`
	TargetID string `json:"targetID"`
}

func (s *CadenceService) MergeProducts(req MergeProductsRequest) (domain.Snapshot, error) {
	if err := s.DB.MergeProducts(req.SourceID, req.TargetID); err != nil {
		return domain.Snapshot{}, err
	}
	s.notifyChanged()
	return s.DB.Snapshot()
}

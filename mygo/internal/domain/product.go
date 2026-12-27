package domain

import (
	"strings"
	"time"
)

type ProductStatus string

const (
	ProductStatusDeveloping   ProductStatus = "developing"
	ProductStatusSampled      ProductStatus = "sampled"
	ProductStatusProduction   ProductStatus = "production"
	ProductStatusDiscontinued ProductStatus = "discontinued"
)

func (s ProductStatus) Valid() bool {
	return s == ProductStatusDeveloping ||
		s == ProductStatusSampled ||
		s == ProductStatusProduction ||
		s == ProductStatusDiscontinued
}

func (s ProductStatus) Label() string {
	switch s {
	case ProductStatusDeveloping:
		return "开发中"
	case ProductStatusSampled:
		return "样品确认"
	case ProductStatusProduction:
		return "量产中"
	case ProductStatusDiscontinued:
		return "已停产"
	default:
		return string(s)
	}
}

type ProductImage struct {
	ID           string    `json:"id"`
	ProductID    string    `json:"productID"`
	VariantID    *string   `json:"variantID,omitempty"`
	FileName     string    `json:"fileName"`
	MimeType     string    `json:"mimeType"`
	Caption      string    `json:"caption"`
	IsCover      bool      `json:"isCover"`
	SortOrder    int       `json:"sortOrder"`
	ThumbDataURL string    `json:"thumbDataURL,omitempty"`
	DataBase64   string    `json:"dataBase64,omitempty"`
	Created      time.Time `json:"created"`
}

type ProductImagePayload struct {
	ID       string `json:"id"`
	MimeType string `json:"mimeType"`
	DataURL  string `json:"dataURL"`
}

type ProductVariant struct {
	ID        string        `json:"id"`
	ProductID string        `json:"productID"`
	Name      string        `json:"name"`
	ColorHex  string        `json:"colorHex"`
	ColorCode string        `json:"colorCode"`
	SKU       string        `json:"sku"`
	SizeSpec  string        `json:"sizeSpec"`
	Status    ProductStatus `json:"status"`
	RefPrice  string        `json:"refPrice"`
	Notes     string        `json:"notes"`
	SortOrder int           `json:"sortOrder"`
	Created   time.Time     `json:"created"`
	Updated   time.Time     `json:"updated"`
}

func NewProductVariant(productID, name string) ProductVariant {
	now := time.Now()
	return ProductVariant{
		ID:        NewID(),
		ProductID: productID,
		Name:      strings.TrimSpace(name),
		ColorHex:  "#64748b",
		Status:    ProductStatusDeveloping,
		Created:   now,
		Updated:   now,
	}
}

func (v *ProductVariant) Normalize() {
	v.Name = strings.TrimSpace(v.Name)
	v.ColorHex = strings.TrimSpace(v.ColorHex)
	if v.ColorHex == "" {
		v.ColorHex = "#64748b"
	}
	v.ColorCode = strings.TrimSpace(v.ColorCode)
	v.SKU = strings.TrimSpace(v.SKU)
	v.SizeSpec = strings.TrimSpace(v.SizeSpec)
	if !v.Status.Valid() {
		v.Status = ProductStatusDeveloping
	}
	v.RefPrice = strings.TrimSpace(v.RefPrice)
}

func (v ProductVariant) Validate() error {
	if strings.TrimSpace(v.Name) == "" {
		return Err("请填写配色或子款名称。")
	}
	if !v.Status.Valid() {
		return Err("产品配色状态无效。")
	}
	return nil
}

type ProductCardLink struct {
	ID        string    `json:"id"`
	ProductID string    `json:"productID"`
	VariantID *string   `json:"variantID,omitempty"`
	CardID    string    `json:"cardID"`
	Created   time.Time `json:"created"`
}

type Product struct {
	ID          string            `json:"id"`
	Name        string            `json:"name"`
	ModelPrefix string            `json:"modelPrefix"`
	Client      string            `json:"client"`
	Brand       string            `json:"brand"`
	Category    string            `json:"category"`
	Unit        string            `json:"unit"`
	Material    string            `json:"material"`
	PackingInfo string            `json:"packingInfo"`
	Tags        []string          `json:"tags"`
	Notes       string            `json:"notes"`
	Starred     bool              `json:"starred"`
	Archived    bool              `json:"archived"`
	Created     time.Time         `json:"created"`
	Updated     time.Time         `json:"updated"`
	Variants    []ProductVariant  `json:"variants"`
	Images      []ProductImage    `json:"images"`
	Files       []Attachment      `json:"files"`
	CardLinks   []ProductCardLink `json:"cardLinks"`
}

func NewProduct(name string) Product {
	now := time.Now()
	id := NewID()
	return Product{
		ID:        id,
		Name:      strings.TrimSpace(name),
		Unit:      "PCS",
		Tags:      []string{},
		Created:   now,
		Updated:   now,
		Variants:  []ProductVariant{},
		Images:    []ProductImage{},
		Files:     []Attachment{},
		CardLinks: []ProductCardLink{},
	}
}

func (p *Product) EnsureSlices() {
	if p.Tags == nil {
		p.Tags = []string{}
	}
	if p.Variants == nil {
		p.Variants = []ProductVariant{}
	}
	if p.Images == nil {
		p.Images = []ProductImage{}
	}
	if p.Files == nil {
		p.Files = []Attachment{}
	}
	if p.CardLinks == nil {
		p.CardLinks = []ProductCardLink{}
	}
	if strings.TrimSpace(p.Unit) == "" {
		p.Unit = "PCS"
	}
	for i := range p.Variants {
		p.Variants[i].Normalize()
		if p.Variants[i].ProductID == "" {
			p.Variants[i].ProductID = p.ID
		}
	}
}

func (p Product) Validate() error {
	if strings.TrimSpace(p.Name) == "" {
		return Err("请填写产品总品名。")
	}
	for _, v := range p.Variants {
		if err := v.Validate(); err != nil {
			return err
		}
	}
	return nil
}

func (s Snapshot) validateProductsBackup(cardSet map[string]struct{}) error {
	if len(s.Products) == 0 {
		return nil
	}
	productIDs := make([]string, len(s.Products))
	productSet := make(map[string]struct{}, len(s.Products))
	var variantIDs, imageIDs, fileIDs, linkIDs []string
	variantOwner := make(map[string]string)

	for i, p := range s.Products {
		productIDs[i] = p.ID
		productSet[p.ID] = struct{}{}
		if err := p.Validate(); err != nil {
			return err
		}
		for _, v := range p.Variants {
			variantIDs = append(variantIDs, v.ID)
			variantOwner[v.ID] = p.ID
		}
		for _, img := range p.Images {
			imageIDs = append(imageIDs, img.ID)
		}
		for _, f := range p.Files {
			fileIDs = append(fileIDs, f.ID)
		}
		for _, l := range p.CardLinks {
			linkIDs = append(linkIDs, l.ID)
		}
	}
	for _, list := range [][]string{productIDs, variantIDs, imageIDs, fileIDs, linkIDs} {
		if err := checkUniqueIDs(list); err != nil {
			return err
		}
	}
	for _, p := range s.Products {
		for _, img := range p.Images {
			if img.VariantID != nil && *img.VariantID != "" && variantOwner[*img.VariantID] != p.ID {
				return Err("备份中的产品图片配色归属无效。")
			}
		}
		for _, l := range p.CardLinks {
			if _, ok := cardSet[l.CardID]; !ok {
				return Err("备份中的产品卡片关联无效。")
			}
			if l.VariantID != nil && *l.VariantID != "" && variantOwner[*l.VariantID] != p.ID {
				return Err("备份中的产品配色关联无效。")
			}
		}
	}
	for _, o := range s.Orders {
		for _, it := range o.Items {
			if it.ProductID != nil && *it.ProductID != "" {
				if _, ok := productSet[*it.ProductID]; !ok {
					return Err("备份中的订单产品关联无效。")
				}
				if it.VariantID != nil && *it.VariantID != "" && variantOwner[*it.VariantID] != *it.ProductID {
					return Err("备份中的订单配色关联无效。")
				}
			}
		}
	}
	return nil
}

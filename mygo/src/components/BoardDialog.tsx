import React, { useCallback, useEffect, useState } from "react";
import { createPortal } from "react-dom";
import { ConfirmModal } from "./Controls";

export function BoardDialog({
  changed = false,
  canSave = true,
  onSave,
  onClose,
  children,
  widthClass = "",
}: {
  changed?: boolean;
  canSave?: boolean;
  onSave?: () => void;
  onClose: () => void;
  children: React.ReactNode;
  widthClass?: string;
}) {
  const [confirming, setConfirming] = useState(false);

  const requestClose = useCallback(() => {
    if (changed) {
      setConfirming(true);
    } else {
      onClose();
    }
  }, [changed, onClose]);

  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if (e.key === "Escape" && !e.isComposing && !confirming) {
        e.stopPropagation();
        requestClose();
      }
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [requestClose, confirming]);

  return createPortal(
    <>
      <div
        className="fixed inset-0 z-[100] flex items-center justify-center bg-black/24 p-5"
        onMouseDown={requestClose}
      >
        <div
          onMouseDown={(e) => e.stopPropagation()}
          style={{ boxShadow: "var(--shadow-dialog)" }}
          className={`max-h-[90vh] max-w-[95vw] overflow-hidden rounded-[14px] bg-[var(--bg-panel)] border border-[var(--hairline-strong)] flex flex-col ${widthClass}`}
        >
          {children}
        </div>
      </div>
      {confirming && (
        <ConfirmModal
          title="要保存更改吗？"
          message="选择“不保存”将丢失本次更改。"
          confirmLabel={canSave && onSave ? "保存" : "不保存"}
          destructive={!(canSave && onSave)}
          secondaryLabel={canSave && onSave ? "不保存" : undefined}
          cancelLabel="继续编辑"
          onResolve={(res) => {
            setConfirming(false);
            if (canSave && onSave) {
              if (res === "confirm") onSave();
              else if (res === "secondary") onClose();
            } else {
              if (res === "confirm") onClose();
            }
          }}
        />
      )}
    </>,
    document.body
  );
}

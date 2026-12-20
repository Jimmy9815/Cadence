import React, { useCallback, useLayoutEffect, useState } from "react";
import { createPortal } from "react-dom";
import { ConfirmModal } from "./Controls";
import {
  acquireDialogDepth,
  releaseDialogDepth,
  useOverlayEscape,
} from "../utils/overlayStack";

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
  const [depth, setDepth] = useState(0);

  useLayoutEffect(() => {
    const layer = acquireDialogDepth();
    setDepth(layer.depth);
    return () => releaseDialogDepth(layer.id);
  }, []);

  const requestClose = useCallback(() => {
    if (changed) {
      setConfirming(true);
    } else {
      onClose();
    }
  }, [changed, onClose]);

  useOverlayEscape(!confirming, requestClose);

  return createPortal(
    <>
      <div
        style={{ zIndex: 100 + depth * 10 }}
        className="fixed inset-0 flex items-center justify-center bg-black/25 dark:bg-black/45 p-5"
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
          title="保存更改？"
          message="不保存将丢失本次修改。"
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

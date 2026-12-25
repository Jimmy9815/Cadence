import React, { useCallback, useLayoutEffect, useState } from "react";
import { createPortal } from "react-dom";
import { ConfirmModal } from "./Controls";
import {
  acquireDialogDepth,
  releaseDialogDepth,
  useOverlayEscape,
} from "../utils/overlayStack";

export function BoardDialog({
  discardOnly = false,
  confirmTitle,
  confirmMessage,
  changed = false,
  canSave = true,
  onSave,
  onClose,
  children,
  widthClass = "",
}: {
  discardOnly?: boolean;
  confirmTitle?: string;
  confirmMessage?: string;
  changed?: boolean;
  canSave?: boolean;
  onSave?: () => void;
  onClose: () => void;
  children: React.ReactNode | ((controls: { requestClose: () => void }) => React.ReactNode);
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
  const save = !discardOnly && canSave ? onSave : undefined;

  return createPortal(
    <>
      <div
        style={{ zIndex: 100 + depth * 10 }}
        className="fixed inset-0 flex items-center justify-center bg-black/25 dark:bg-black/45 p-5"
        onMouseDown={requestClose}
      >
        <div
          role="dialog"
          aria-modal="true"
          onMouseDown={(e) => e.stopPropagation()}
          style={{ boxShadow: "var(--shadow-dialog)" }}
          className={`max-h-[90vh] max-w-[95vw] overflow-hidden rounded-[14px] bg-[var(--bg-panel)] border border-[var(--hairline-strong)] flex flex-col ${widthClass}`}
        >
          {typeof children === "function" ? children({ requestClose }) : children}
        </div>
      </div>
      {confirming && (
        <ConfirmModal
          title={confirmTitle ?? (discardOnly ? "放弃当前内容？" : "保存更改？")}
          message={confirmMessage ?? (discardOnly ? "关闭后已输入或已解析的内容不会入库。" : "不保存将丢失本次修改。")}
          confirmLabel={discardOnly ? "放弃退出" : save ? "保存" : "不保存"}
          destructive={!save}
          secondaryLabel={save ? "不保存" : undefined}
          cancelLabel="继续编辑"
          onResolve={(res) => {
            setConfirming(false);
            if (res === "confirm" && save) save();
            else if (res !== "cancel") onClose();
          }}
        />
      )}
    </>,
    document.body
  );
}

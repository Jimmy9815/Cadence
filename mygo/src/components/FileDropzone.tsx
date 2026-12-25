import { useDropzone, type Accept } from "react-dropzone";

export const SPREADSHEET_ACCEPT: Accept = {
  "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet": [".xlsx"],
  "application/vnd.ms-excel": [".xls"],
  "text/csv": [".csv"],
};
export const IMAGE_ACCEPT: Accept = {
  "image/jpeg": [".jpg", ".jpeg"],
  "image/png": [".png"],
  "image/webp": [".webp"],
  "image/heic": [".heic"],
};
export const SPREADSHEET_AND_IMAGE_ACCEPT = { ...SPREADSHEET_ACCEPT, ...IMAGE_ACCEPT };

interface DropzoneProps {
  accept?: Accept;
  multiple?: boolean;
  disabled?: boolean;
  noClick?: boolean;
  noPaste?: boolean;
  onNativeClick?: () => void;
  onDropFiles: (files: File[]) => void;
  onReject?: (message: string) => void;
  className?: string;
  children: (state: {
    isDragActive: boolean;
    isDragAccept: boolean;
    isDragReject: boolean;
    open: () => void;
  }) => React.ReactNode;
}

export function FileDropzone({
  accept, multiple = false, disabled = false, noClick = false, noPaste = true,
  onNativeClick, onDropFiles, onReject, className, children,
}: DropzoneProps) {
  const zone = useDropzone({
    accept, multiple, disabled, noClick: !!onNativeClick || noClick, noKeyboard: noClick, noPaste,
    onDropAccepted: onDropFiles,
    onDropRejected: (rejections) => {
      if (rejections.some(({ errors }) => errors.some(({ code }) => code === "too-many-files"))) {
        onReject?.("一次只能选择一个文件");
        return;
      }
      const kind = accept === IMAGE_ACCEPT ? "图片" : accept === SPREADSHEET_ACCEPT ? "表格" : "表格或图片";
      onReject?.(`不支持的文件格式，请拖入${kind}文件`);
    },
  });
  const open = () => {
    if (!disabled) (onNativeClick ?? zone.open)();
  };
  const { isDragActive, isDragAccept, isDragReject } = zone;
  return (
    <div {...zone.getRootProps({
      className,
      onClick: onNativeClick && !noClick ? open : undefined,
      onKeyDown: (event) => {
        if (onNativeClick && event.target === event.currentTarget && ["Enter", " "].includes(event.key)) {
          event.preventDefault();
          event.stopPropagation();
          open();
        }
      },
    })}>
      <input {...zone.getInputProps()} />
      {children({ isDragActive, isDragAccept, isDragReject, open })}
    </div>
  );
}

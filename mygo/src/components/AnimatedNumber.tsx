import NumberFlow, { type Format } from "@number-flow/react";
import { orderPercent } from "../utils/format";

interface NumberProps {
  value: number;
  className?: string;
  style?: React.CSSProperties;
}

export function AnimatedNumber({
  value, className = "", style, format, suffix,
}: NumberProps & { format?: Format; suffix?: string }) {
  const props = { className: `tabular-nums ${className}`, style };
  if (typeof window === "undefined" || typeof customElements === "undefined") {
    return <span {...props}>{value.toLocaleString("en-US", format)}{suffix}</span>;
  }
  return <NumberFlow {...props} value={value} format={format} suffix={suffix} locales="en-US" willChange />;
}

export function AnimatedQty({ value, ...props }: NumberProps) {
  return <AnimatedNumber {...props} value={Number.isFinite(value) ? value : 0} format={{ maximumFractionDigits: 6 }} />;
}

export function AnimatedPercent({ value, total, ...props }: NumberProps & { total: number }) {
  const label = orderPercent(value, total);
  if (label === "<1%") return <span {...props} className={`tabular-nums ${props.className ?? ""}`}>{label}</span>;
  return <AnimatedNumber {...props} value={Number.parseInt(label, 10)} suffix="%" />;
}

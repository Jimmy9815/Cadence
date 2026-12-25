export function shipmentUnitMismatch(source?: string, target?: string): boolean {
  const normalize = (unit?: string) => unit?.replace(/\s+/g, "").toLowerCase() ?? "";
  const from = normalize(source);
  const to = normalize(target);
  return !!from && !!to && from !== to;
}

// Postgres sends timestamps with up to 6 decimals ("…:43.123456+00:00"), which not
// every browser's Date.parse accepts. Cut the fraction to milliseconds first.
export function parseTs(t) {
  if (!t) return 0;
  const v = Date.parse(String(t).replace(/(\.\d{3})\d+/, '$1'));
  return isNaN(v) ? 0 : v;
}

export const money = (n: number): string => {
  const a = Math.abs(n);
  const s = a >= 1e9 ? `${(a / 1e9).toFixed(2)}B` : a >= 1e6 ? `${(a / 1e6).toFixed(2)}M` : a >= 1e4 ? `${(a / 1e3).toFixed(1)}K` : a.toFixed(2);
  return `${n < 0 ? '-' : ''}$${s}`;
};
export const px = (n: number): string => (Math.abs(n) >= 100 ? n.toFixed(2) : Math.abs(n) >= 1 ? n.toFixed(3) : n.toFixed(4));
export const pct = (n: number, d = 2): string => `${(n * 100).toFixed(d)}%`;
export const qty = (n: number): string => n.toLocaleString('en-US', { maximumFractionDigits: 2 });
export const signClass = (n: number): string => (n > 0 ? 'up' : n < 0 ? 'down' : '');

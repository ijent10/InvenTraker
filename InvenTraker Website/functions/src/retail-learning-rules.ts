export type PriceReport = { reporterID: string; priceMinor: number; observedAt: number }
export type AliasVote = { reporterID: string; barcode: string; observedAt: number }
// Shared server rules. Money is integer minor units; no floating-point averaging.
export function consensusPrice(reports: PriceReport[], now: number = Date.now()) {
  const latest = new Map<string, PriceReport>();
  for (const report of reports) {
    if (!report.reporterID || !Number.isSafeInteger(report.priceMinor) || report.priceMinor <= 0 || report.priceMinor > 10000000
        || !Number.isFinite(report.observedAt) || report.observedAt > now || now - report.observedAt > 30 * 86400000) continue;
    const prior = latest.get(report.reporterID);
    if (!prior || report.observedAt >= prior.observedAt) latest.set(report.reporterID, report);
  }
  const values = [...latest.values()].map(r => r.priceMinor).sort((a,b) => a-b);
  if (!values.length) return null;
  const median = values.length % 2 ? values[(values.length-1)/2] : Math.round((values[values.length/2-1]+values[values.length/2])/2);
  const counts = new Map<number, number>();
  for (const value of values) counts.set(value, (counts.get(value) || 0) + 1);
  const ranked = [...counts].sort((a,b) => b[1]-a[1] || Math.abs(a[0]-median)-Math.abs(b[0]-median) || a[0]-b[0]);
  const winner = ranked[0];
  const dominant = winner[1] >= 3 && winner[1] / values.length >= 0.5;
  return { priceMinor: dominant ? winner[0] : median, method: dominant ? 'consensus_mode' : 'median',
    independentReports: values.length, supportingReports: dominant ? winner[1] : values.filter(v => v === median).length,
    status: values.length >= 3 ? 'community' : 'tentative', updatedAt: now };
}
export function aliasConsensus(votes: AliasVote[]) {
  const latest = new Map<string, AliasVote>();
  for (const vote of votes) if (vote.reporterID && /^\d{8,14}$/.test(vote.barcode)) {
    const prior = latest.get(vote.reporterID);
    if (!prior || vote.observedAt >= prior.observedAt) latest.set(vote.reporterID, vote);
  }
  const counts = new Map<string, number>();
  for (const vote of latest.values()) counts.set(vote.barcode, (counts.get(vote.barcode) || 0)+1);
  const ranked = [...counts].sort((a,b) => b[1]-a[1] || a[0].localeCompare(b[0]));
  if (!ranked.length || ranked[0][1] < 3 || ranked[0][1]/latest.size < .7) return null;
  return { barcode: ranked[0][0], confirmations: ranked[0][1], confidence: ranked[0][1]/latest.size };
}

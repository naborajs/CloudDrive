import { extractCsvChartSeries, parseCsv, serializeCsv } from '../src/lib/csvParser';

describe('csvParser and chart series extraction', () => {
  it('parses quoted CSV fields and round-trips cleanly', () => {
    const raw = 'Name,"Amount, USD"\n"Alpha, Inc",120\nBeta,340';
    const rows = parseCsv(raw);
    expect(rows).toEqual([
      ['Name', 'Amount, USD'],
      ['Alpha, Inc', '120'],
      ['Beta', '340'],
    ]);
    expect(serializeCsv(rows)).toBe(raw);
  });

  it('extracts numeric bar chart series automatically', () => {
    const rows = parseCsv('Month,Downloads\nOct,120\nNov,240\nDec,611');
    const series = extractCsvChartSeries(rows);
    expect(series).not.toBeNull();
    expect(series?.labelName).toBe('Month');
    expect(series?.valueName).toBe('Downloads');
    expect(series?.maxValue).toBe(611);
    expect(series?.points.length).toBe(3);
  });

  it('detects empty CSV gracefully with fallback table', () => {
    const rows = parseCsv('');
    expect(rows.length).toBeGreaterThanOrEqual(2);
    expect(rows[0].length).toBe(2);
  });
});

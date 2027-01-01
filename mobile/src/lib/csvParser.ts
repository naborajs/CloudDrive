export function parseCsv(text: string): string[][] {
  const rows: string[][] = [];
  let row: string[] = [];
  let cell = '';
  let inQuotes = false;
  const s = String(text || '').replace(/\r\n/g, '\n').replace(/\r/g, '\n');
  const len = s.length;
  let segStart = 0;

  for (let i = 0; i < len; i++) {
    const code = s.charCodeAt(i);
    if (inQuotes) {
      if (code === 34) {
        if (i > segStart) cell += s.slice(segStart, i);
        if (i + 1 < len && s.charCodeAt(i + 1) === 34) {
          cell += '"';
          i++;
          segStart = i + 1;
        } else {
          inQuotes = false;
          segStart = i + 1;
        }
      }
    } else if (code === 34) {
      if (i > segStart) cell += s.slice(segStart, i);
      inQuotes = true;
      segStart = i + 1;
    } else if (code === 44) {
      row.push(segStart === 0 && cell === '' ? s.slice(0, i) : cell + s.slice(segStart, i));
      cell = '';
      segStart = i + 1;
    } else if (code === 10) {
      row.push(cell + s.slice(segStart, i));
      rows.push(row);
      row = [];
      cell = '';
      segStart = i + 1;
    }
  }
  if (segStart < len) cell += s.slice(segStart, len);
  if (cell.length > 0 || row.length > 0) {
    row.push(cell);
    rows.push(row);
  }
  return rows.length > 0 ? rows : [['Column 1', 'Value'], ['Item 1', '0']];
}

export function serializeCsv(rows: string[][]): string {
  return rows
    .map((r) =>
      r
        .map((c) => {
          const val = String(c ?? '');
          if (val.includes(',') || val.includes('"') || val.includes('\n')) {
            return `"${val.replace(/"/g, '""')}"`;
          }
          return val;
        })
        .join(',')
    )
    .join('\n');
}

export interface CsvChartSeries {
  labelCol: number;
  valueCol: number;
  labelName: string;
  valueName: string;
  points: Array<{ label: string; value: number }>;
  maxValue: number;
}

export function extractCsvChartSeries(rows: string[][]): CsvChartSeries | null {
  if (rows.length < 2) return null;
  const headers = rows[0];
  const dataRows = rows.slice(1);
  let valueCol = -1;
  let labelCol = 0;

  for (let col = 0; col < headers.length; col++) {
    const nums = dataRows
      .map((r) => parseFloat(String(r[col] ?? '').replace(/[$,%\s]/g, '')))
      .filter((n) => Number.isFinite(n));
    if (nums.length >= Math.max(1, Math.floor(dataRows.length * 0.5))) {
      valueCol = col;
      break;
    }
  }
  if (valueCol < 0) return null;
  if (labelCol === valueCol && headers.length > 1) labelCol = 1;

  const points = dataRows.slice(0, 24).map((r, idx) => {
    const rawVal = parseFloat(String(r[valueCol] ?? '').replace(/[$,%\s]/g, ''));
    return {
      label: String(r[labelCol] ?? `Row ${idx + 1}`).slice(0, 14),
      value: Number.isFinite(rawVal) ? Math.max(0, rawVal) : 0,
    };
  });
  const maxValue = Math.max(1, ...points.map((p) => p.value));
  return {
    labelCol,
    valueCol,
    labelName: headers[labelCol] || `Col ${labelCol + 1}`,
    valueName: headers[valueCol] || `Col ${valueCol + 1}`,
    points,
    maxValue,
  };
}

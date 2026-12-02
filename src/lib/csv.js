// One CSV writer for every Studio download. Every cell is quoted, and a cell that a spreadsheet would run
// as a formula (starting with = + - @, a tab or a line break) gets a ' in front: names typed on public
// forms or in a school's class list end up in these files. Plain numbers, such as phone numbers
// (+919845012345) or -5, are left as they are.
export function csvCell(value) {
  let text = value == null ? "" : String(value);
  if (/^[=@\t\r\n]/.test(text) || /^[+-](?!\d+(\.\d+)?$)/.test(text)) text = `'${text}`;
  return `"${text.replaceAll('"', '""')}"`;
}

export const toCsv = (rows) => rows.map((row) => row.map(csvCell).join(",")).join("\r\n");

// Browser only: save rows (first row = headings) as a UTF-8 CSV that Excel opens with the right letters.
export function downloadCsv(filename, rows) {
  const url = URL.createObjectURL(new Blob(["\ufeff", toCsv(rows)], { type: "text/csv;charset=utf-8" }));
  const link = Object.assign(document.createElement("a"), { href: url, download: filename });
  link.click();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
}

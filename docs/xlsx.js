// Ghi tệp Excel ngay trong trình duyệt. Kiểu ô theo kiểu dữ liệu, không đoán theo mặt chữ: chữ luôn là chữ (kể cả “001234” hay “=1+1”), số là số, ngày là ngày.
// Một giá trị: null | chuỗi | {n: "12.5", unit} | {d: "2026-12-31"} | {z: "2026-12-31T10:00:00+07:00"}.
const enc = new TextEncoder();
export const xml = (s) => s.replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" })[c]);
export const clean = (s) => String(s).replace(/\r\n?/g, "\n").replace(/[\x00-\x08\x0b\x0c\x0e-\x1f\ufffe\uffff]/g, "").replace(/[\ud800-\udbff](?![\udc00-\udfff])|(?<![\ud800-\udbff])[\udc00-\udfff]/g, "");
export const KEEP = /^\s*(?:[=+\-@]|[\d.,]+\s*$)/; // chữ mà Excel sẽ hiểu khác đi nếu có người sửa ô

export const column = (n) => (n > 26 ? column(Math.floor((n - 1) / 26)) : "") + String.fromCharCode(65 + ((n - 1) % 26));
export const serial = (iso) => Date.parse(`${iso}T00:00:00Z`) / 86400000 + 25569;
export const DATE = "dd\\/mm\\/yyyy";

// Ép dữ liệu; trình duyệt cũ không có thì trả null và tệp để nguyên, không nén.
export async function deflate(bytes, kind) {
  try {
    return new Uint8Array(await new Response(new Blob([bytes]).stream().pipeThrough(new CompressionStream(kind))).arrayBuffer());
  } catch {
    return null;
  }
}

let crcTable;
export function crc32(bytes, so_far = 0) {
  crcTable ??= Uint32Array.from({ length: 256 }, (_, n) => { for (let k = 0; k < 8; k++) n = n & 1 ? 0xedb88320 ^ (n >>> 1) : n >>> 1; return n; });
  let c = ~so_far;
  for (let i = 0; i < bytes.length; i++) c = crcTable[(c ^ bytes[i]) & 255] ^ (c >>> 8);
  return (c ^ 0xffffffff) >>> 0;
}

// Phần dài được ép dần từng đoạn, không giữ cả phần chưa ép trong bộ nhớ.
export class Packed {
  constructor() {
    this.crc = 0; this.size = 0; this.raw = [];
    try { const s = new CompressionStream("deflate-raw"); this.writer = s.writable.getWriter(); this.done = new Response(s.readable).blob(); this.packed = true; } catch { this.packed = false; }
  }
  async write(text) {
    const bytes = enc.encode(text);
    this.crc = crc32(bytes, this.crc); this.size += bytes.length;
    if (this.packed) { await this.writer.ready; await this.writer.write(bytes); } else this.raw.push(bytes);
  }
  async end() {
    if (this.packed) await this.writer.close();
    this.body = this.packed ? await this.done : new Blob(this.raw);
    return this;
  }
}

export async function zip(files) {
  const parts = [], central = [];
  let at = 0;
  const words = (list) => { const b = new DataView(new ArrayBuffer(list.reduce((s, [size]) => s + size, 0))); let p = 0; for (const [size, v] of list) { if (size === 2) b.setUint16(p, v, true); else b.setUint32(p, v, true); p += size; } return new Uint8Array(b.buffer); };
  for (const [name, item] of files) {
    const path = enc.encode(name);
    let { body, crc, size: full, packed } = item;                               // phần lớn đã ép sẵn (Packed)
    if (typeof item === "string") { const raw = enc.encode(item), small = await deflate(raw, "deflate-raw"); body = small ?? raw; packed = Boolean(small); crc = crc32(raw); full = raw.length; }
    const length = body.size ?? body.length;
    if (full > 0xffffffff || at + length > 0xffffffff) throw new Error("Tệp quá lớn. Hãy thu hẹp phạm vi.");
    const same = [[2, 20], [2, 0x800], [2, packed ? 8 : 0], [2, 0], [2, 0x21], [4, crc], [4, length], [4, full], [2, path.length], [2, 0]];
    parts.push(words([[4, 0x04034b50], ...same]), path, body);
    central.push(words([[4, 0x02014b50], [2, 20], ...same, [2, 0], [2, 0], [2, 0], [4, 0], [4, at]]), path);
    at += 30 + path.length + length;
  }
  const size = central.reduce((s, b) => s + b.length, 0);
  return new Blob([...parts, ...central, words([[4, 0x06054b50], [2, 0], [2, 0], [2, files.length], [2, files.length], [4, size], [4, at], [2, 0]])], { type: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet" });
}

export const NS = 'xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"', REL = "http://schemas.openxmlformats.org/officeDocument/2006/relationships", PKG = "http://schemas.openxmlformats.org/package/2006", TOP = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>';
export const item = (t) => `<si><t xml:space="preserve">${xml(t.replace(/_(?=x[0-9A-Fa-f]{4}_)/g, "_x005F_"))}</t></si>`;

export class Book {
  constructor() {
    this.sheets = []; this.strings = new Map();
    this.fonts = ['<font><sz val="11"/><name val="Calibri"/><family val="2"/></font>']; this.fills = ['<fill><patternFill patternType="none"/></fill>', '<fill><patternFill patternType="gray125"/></fill>'];
    this.formats = []; this.styles = ['<xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>'];
  }
  #pick(list, item) { const i = list.indexOf(item); return i >= 0 ? i : list.push(item) - 1; }
  style({ bold, size = 11, color, fill, border, format, text, left, wrap, middle }) {
    const font = this.#pick(this.fonts, `<font>${bold ? "<b/>" : ""}<sz val="${size}"/>${color ? `<color rgb="FF${color}"/>` : ""}<name val="Calibri"/><family val="2"/></font>`);
    const paint = fill ? this.#pick(this.fills, `<fill><patternFill patternType="solid"><fgColor rgb="FF${fill}"/></patternFill></fill>`) : 0;
    const number = text ? 49 : format ? 164 + this.#pick(this.formats, format) : 0;
    const align = wrap || left ? `<alignment${left ? ' horizontal="left"' : ""}${wrap ? ` vertical="${middle ? "center" : "top"}" wrapText="1"` : ""}/>` : "";
    return this.#pick(this.styles, `<xf numFmtId="${number}" fontId="${font}" fillId="${paint}" borderId="${border ? 1 : 0}" xfId="0"${text ? ' quotePrefix="1"' : ""} applyNumberFormat="1" applyFont="1" applyFill="1" applyBorder="1"${align ? ` applyAlignment="1">${align}</xf>` : "/>"}`);
  }
  sheet(name, widths, freeze) {
    const rows = new Map();
    const put = (row, col, value, look = {}) => {
      const at = `${column(col)}${row}`;
      let cell;
      if (value === null || value === undefined || value === "" || (typeof value === "string" && !clean(value))) cell = `<c r="${at}" s="${this.style(look)}"/>`;
      else if (typeof value === "string") {
        const t = clean(value);
        if (t.length > 32767) throw new Error("Có nội dung dài hơn 32.767 ký tự, Excel không chứa được trong một ô.");
        if (!this.strings.has(t)) this.strings.set(t, this.strings.size);
        cell = `<c r="${at}" s="${this.style({ ...look, text: KEEP.test(t) })}" t="s"><v>${this.strings.get(t)}</v></c>`;
      } else if (value.d) cell = `<c r="${at}" s="${this.style({ ...look, format: DATE })}"><v>${serial(value.d)}</v></c>`;
      else if (value.z) {
        const vn = new Date(Math.floor(Date.parse(value.z) / 1000) * 1000 + 7 * 3600000); // giờ Việt Nam
        cell = `<c r="${at}" s="${this.style({ ...look, format: `${DATE} hh:mm:ss` })}"><v>${vn.getTime() / 86400000 + 25569}</v></c>`;
      } else {
        if (!/^-?\d+(\.\d+)?$/.test(String(value.n))) throw new Error(`Giá trị số không hợp lệ: ${value.n}`);
        cell = `<c r="${at}" s="${this.style({ ...look, format: value.unit ? `General" ${clean(value.unit).replaceAll('"', '""')}"` : null })}"><v>${value.n}</v></c>`;
      }
      if (!rows.has(row)) rows.set(row, []);
      rows.get(row)[col] = cell;
    };
    this.sheets.push({ name, widths, freeze, rows });
    // Bảng có khung và dòng tên cột. Trả về dòng trống kế tiếp.
    const table = (row, head, body, left = false) => {
      [head, ...body].forEach((values, i) => values.forEach((v, j) => put(row + i, j + 1, v, { border: true, wrap: true, left, ...(i ? {} : { bold: true, fill: "DCE6F1" }) })));
      return row + body.length + 2;
    };
    return { put, table };
  }
  styleSheet() {
    const side = (k) => `<${k} style="thin"><color rgb="FF999999"/></${k}>`;
    return `${TOP}<styleSheet ${NS}>${this.formats.length ? `<numFmts count="${this.formats.length}">${this.formats.map((f, i) => `<numFmt numFmtId="${164 + i}" formatCode="${xml(f)}"/>`).join("")}</numFmts>` : ""}<fonts count="${this.fonts.length}">${this.fonts.join("")}</fonts><fills count="${this.fills.length}">${this.fills.join("")}</fills><borders count="2"><border><left/><right/><top/><bottom/><diagonal/></border><border>${["left", "right", "top", "bottom"].map(side).join("")}<diagonal/></border></borders><cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs><cellXfs count="${this.styles.length}">${this.styles.join("")}</cellXfs><cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles></styleSheet>`;
  }
  async save() {
    const type = (path, kind) => `<Override PartName="${path}" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.${kind}+xml"/>`;
    const body = ({ widths, freeze, rows }, i) => {
      const [, letters, row] = /^([A-Z]+)(\d+)$/.exec(freeze ?? "A1"), x = [...letters].reduce((n, c) => n * 26 + c.charCodeAt(0) - 64, 0) - 1, y = row - 1;
      const pane = x || y ? `<pane${x ? ` xSplit="${x}"` : ""}${y ? ` ySplit="${y}"` : ""} topLeftCell="${freeze}" activePane="${x && y ? "bottomRight" : x ? "topRight" : "bottomLeft"}" state="frozen"/>` : "";
      return `${TOP}<worksheet ${NS}><sheetViews><sheetView${i ? "" : ' tabSelected="1"'} workbookViewId="0">${pane}</sheetView></sheetViews><sheetFormatPr defaultRowHeight="15"/><cols>${widths.map((w, n) => `<col min="${n + 1}" max="${n + 1}" width="${w}" customWidth="1"/>`).join("")}</cols><sheetData>${
        [...rows].sort((a, b) => a[0] - b[0]).map(([n, cells]) => `<row r="${n}">${cells.filter(Boolean).join("")}</row>`).join("")}</sheetData><pageMargins left="0.5" right="0.5" top="0.6" bottom="0.6" header="0.3" footer="0.3"/><pageSetup paperSize="9" orientation="landscape"/></worksheet>`;
    };
    const parts = this.sheets.map((s, i) => [`xl/worksheets/sheet${i + 1}.xml`, body(s, i)]);
    const strings = [...this.strings.keys()].map(item).join("");
    return zip([
      ["[Content_Types].xml", `${TOP}<Types xmlns="${PKG}/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/>${type("/xl/workbook.xml", "sheet.main")}${parts.map(([p]) => type(`/${p}`, "worksheet")).join("")}${type("/xl/styles.xml", "styles")}${type("/xl/sharedStrings.xml", "sharedStrings")}</Types>`],
      ["_rels/.rels", `${TOP}<Relationships xmlns="${PKG}/relationships"><Relationship Id="rId1" Type="${REL}/officeDocument" Target="xl/workbook.xml"/></Relationships>`],
      ["xl/workbook.xml", `${TOP}<workbook ${NS} xmlns:r="${REL}"><sheets>${this.sheets.map((s, i) => `<sheet name="${xml(s.name)}" sheetId="${i + 1}" r:id="rId${i + 1}"/>`).join("")}</sheets></workbook>`],
      ["xl/_rels/workbook.xml.rels", `${TOP}<Relationships xmlns="${PKG}/relationships">${parts.map(([p], i) => `<Relationship Id="rId${i + 1}" Type="${REL}/worksheet" Target="${p.slice(3)}"/>`).join("")}<Relationship Id="rId${parts.length + 1}" Type="${REL}/styles" Target="styles.xml"/><Relationship Id="rId${parts.length + 2}" Type="${REL}/sharedStrings" Target="sharedStrings.xml"/></Relationships>`],
      ...parts,
      ["xl/styles.xml", this.styleSheet()],
      ["xl/sharedStrings.xml", `${TOP}<sst ${NS} uniqueCount="${this.strings.size}">${strings}</sst>`],
    ]);
  }
}

// Tạo tệp PDF ngay trong trình duyệt, nhúng phông Noto Sans (giấy phép OFL, thư mục fonts) để chữ Việt đúng trên mọi máy và tìm, chép được. Chỉ nhúng các chữ có dùng.
import { deflate } from "./xlsx.js";

const MM = 72 / 25.4;
const f2 = (n) => String(Math.round(n * 100) / 100);
const hex4 = (n) => n.toString(16).padStart(4, "0").toUpperCase();
const utf16 = (s) => [...Array(s.length).keys()].map((i) => hex4(s.charCodeAt(i))).join("");

// Ký hiệu Noto Sans không có: vẽ bằng nét. [bề rộng, nét vẽ] theo phần nghìn cỡ chữ.
const DRAWN = {
  "≥": [572, "60 580 m 510 395 l 60 210 l S 60 80 m 510 80 l S"], "≤": [572, "510 580 m 60 395 l 510 210 l S 60 80 m 510 80 l S"],
  "≠": [572, "60 460 m 510 460 l S 60 260 m 510 260 l S 400 610 m 170 110 l S"], "≈": [572, "50 410 m 160 540 230 480 285 450 c 340 420 410 360 520 490 c S 50 210 m 160 340 230 280 285 250 c 340 220 410 160 520 290 c S"],
  "→": [850, "60 340 m 780 340 l S 570 530 m 780 340 l 570 150 l S"], "←": [850, "790 340 m 70 340 l S 280 530 m 70 340 l 280 150 l S"],
  "✓": [650, "60 330 m 240 90 l 580 650 l S"], "√": [650, "40 330 m 140 380 l 270 60 l 430 780 l 620 780 l S"], "∞": [800, "400 340 m 300 520 80 520 80 340 c 80 160 300 160 400 340 c 500 520 720 520 720 340 c 720 160 500 160 400 340 c S"],
};
const MARKS = Object.keys(DRAWN);

class Font {
  constructor(buffer, name) {
    this.view = new DataView(buffer); this.bytes = new Uint8Array(buffer); this.name = name; this.used = new Map([[0, ""]]);
    const v = this.view, T = (this.tables = {});
    for (let i = 0, n = v.getUint16(4); i < n; i++) T[String.fromCharCode(...this.bytes.subarray(12 + i * 16, 16 + i * 16))] = [v.getUint32(20 + i * 16), v.getUint32(24 + i * 16)];
    this.em = v.getUint16(T.head[0] + 18); this.box = [36, 38, 40, 42].map((o) => v.getInt16(T.head[0] + o)); this.long = v.getInt16(T.head[0] + 50) === 1;
    this.up = v.getInt16(T.hhea[0] + 4); this.down = v.getInt16(T.hhea[0] + 6); this.metrics = v.getUint16(T.hhea[0] + 34); this.count = v.getUint16(T.maxp[0] + 4); this.map = this.#cmap();
  }
  #cmap() {
    const v = this.view, at = this.tables.cmap[0], map = new Map();
    let best = 0, kind = 0;
    for (let i = 0; i < v.getUint16(at + 2); i++) { const o = at + v.getUint32(at + 8 + i * 8), f = v.getUint16(o); if ((f === 4 || f === 12) && f > kind) [best, kind] = [o, f]; }
    if (kind === 12) {
      for (let i = 0, n = v.getUint32(best + 12); i < n; i++) { const o = best + 16 + i * 12, a = v.getUint32(o), g = v.getUint32(o + 8); for (let c = a; c <= v.getUint32(o + 4); c++) map.set(c, g + c - a); }
    } else {
      const n = v.getUint16(best + 6), end = best + 14, start = end + n + 2, delta = start + n, range = delta + n;
      for (let i = 0; i < n; i += 2) for (let c = v.getUint16(start + i), r = v.getUint16(range + i); c <= v.getUint16(end + i) && c < 0xffff; c++) {
        const g = r ? v.getUint16(range + i + r + (c - v.getUint16(start + i)) * 2) : c;
        if (g || !r) map.set(c, (g + v.getUint16(delta + i)) & 0xffff);
      }
    }
    return map;
  }
  glyph(char) { return this.map.get(char.codePointAt(0)); }
  advance(g) { return (this.view.getUint16(this.tables.hmtx[0] + Math.min(g, this.metrics - 1) * 4) * 1000) / this.em; }
  #place(g) { const at = this.tables.loca[0], v = this.view; return this.long ? [v.getUint32(at + g * 4), v.getUint32(at + g * 4 + 4)] : [v.getUint16(at + g * 2) * 2, v.getUint16(at + g * 2 + 2) * 2]; }
  // Giữ nguyên số thứ tự chữ, bỏ hình của chữ không dùng.
  subset() {
    const keep = new Set(this.used.keys()), glyf = this.tables.glyf[0], v = this.view;
    for (const g of keep) { // chữ ghép (ví dụ “ệ”) cần cả các phần của nó; tập hợp lớn dần trong lúc duyệt
      const [a, b] = this.#place(g);
      if (b === a || v.getInt16(glyf + a) >= 0) continue;
      for (let o = glyf + a + 10, more = true; more;) { const flags = v.getUint16(o); keep.add(v.getUint16(o + 2)); o += 4 + (flags & 1 ? 4 : 2) + (flags & 8 ? 2 : flags & 64 ? 4 : flags & 128 ? 8 : 0); more = Boolean(flags & 32); }
    }
    const loca = new DataView(new ArrayBuffer((this.count + 1) * 4)), shapes = [];
    let at = 0;
    for (let g = 0; g < this.count; g++) {
      loca.setUint32(g * 4, at);
      if (!keep.has(g)) continue;
      const [a, b] = this.#place(g), size = (b - a + 3) & ~3, shape = new Uint8Array(size);
      shape.set(this.bytes.subarray(glyf + a, glyf + b)); shapes.push(shape); at += size;
    }
    loca.setUint32(this.count * 4, at);
    const part = (name) => this.bytes.slice(this.tables[name][0], this.tables[name][0] + this.tables[name][1]);
    const head = part("head"); new DataView(head.buffer).setInt16(50, 1);
    const outline = new Uint8Array(at); let p = 0; for (const s of shapes) { outline.set(s, p); p += s.length; }
    const tables = [...["cvt ", "fpgm", "prep"].filter((n) => this.tables[n]).map((n) => [n, part(n)]), ["glyf", outline], ["head", head], ["hhea", part("hhea")], ["hmtx", part("hmtx")], ["loca", new Uint8Array(loca.buffer)], ["maxp", part("maxp")]].sort((a, b) => (a[0] < b[0] ? -1 : 1));
    const n = tables.length, power = 2 ** Math.floor(Math.log2(n)), out = new Uint8Array(12 + n * 16 + tables.reduce((s, [, b]) => s + ((b.length + 3) & ~3), 0)), w = new DataView(out.buffer);
    [0x10000, 0].forEach((x, i) => w.setUint32(i * 4, x)); w.setUint16(4, n); w.setUint16(6, power * 16); w.setUint16(8, Math.log2(power)); w.setUint16(10, n * 16 - power * 16);
    let o = 12 + n * 16;
    tables.forEach(([name, b], i) => {
      out.set(b, o);
      let sum = 0; for (let k = 0; k < b.length; k += 4) sum = (sum + w.getUint32(o + k)) >>> 0;
      [...name].forEach((c, k) => w.setUint8(12 + i * 16 + k, c.charCodeAt(0))); w.setUint32(16 + i * 16, sum); w.setUint32(20 + i * 16, o); w.setUint32(24 + i * 16, b.length);
      o += (b.length + 3) & ~3;
    });
    return out;
  }
}

export class Pdf {
  // fonts: {regular, bold}, mỗi cái là ArrayBuffer của tệp .ttf
  constructor({ title, line, foot, fonts, wide = false }) {
    Object.assign(this, { title, line, foot });
    this.fonts = { n: new Font(fonts.regular, "NotoSans-Regular"), b: new Font(fonts.bold, "NotoSans-Bold") };
    [this.W, this.H] = wide ? [297 * MM, 210 * MM] : [210 * MM, 297 * MM]; this.left = 12 * MM; this.width = this.W - 24 * MM; this.top = this.H - 16 * MM; this.bottom = 14 * MM;
    this.marks = new Set(); this.pages = []; this.unknown = new Set();
    this.#page();
  }
  #page() { this.out = []; this.pages.push(this.out); this.y = this.top; }
  // Chuỗi thành các chữ có bề rộng; chữ không có trong phông thì vẽ, không vẽ được thì ghi “?” và nhớ lại.
  #glyphs(text, face) {
    const font = this.fonts[face];
    return [...text.normalize("NFC")].map((c) => {
      const g = font.glyph(c);
      if (g) return { c, g, w: font.advance(g) };
      if (DRAWN[c]) return { c, mark: MARKS.indexOf(c) + 1, w: DRAWN[c][0] };
      if (/\s/.test(c)) return { c: " ", g: font.glyph(" "), w: font.advance(font.glyph(" ")) };
      this.unknown.add(c);
      return { c: "?", g: font.glyph("?"), w: font.advance(font.glyph("?")) };
    });
  }
  // Ngắt dòng theo bề rộng: ở dấu cách, từ quá dài thì cắt giữa từ.
  wrap(text, face, size, width) {
    const lines = [], wide = (list) => (list.reduce((s, x) => s + x.w, 0) * size) / 1000;
    for (const row of String(text).split(/\r\n?|\n/)) {
      let line = [];
      for (const word of row.split(/[ \t]+/).filter(Boolean)) {
        let glyphs = this.#glyphs(word, face);
        const space = this.#glyphs(" ", face);
        if (line.length && wide(line) + wide(space) + wide(glyphs) <= width) { line = [...line, ...space, ...glyphs]; continue; }
        if (line.length) lines.push(line);
        while (glyphs.length > 1 && wide(glyphs) > width) { let k = 1; while (k < glyphs.length && wide(glyphs.slice(0, k + 1)) <= width) k++; lines.push(glyphs.slice(0, k)); glyphs = glyphs.slice(k); }
        line = glyphs;
      }
      lines.push(line);
    }
    return lines;
  }
  #draw(line, x, y, face, size, color = "0 g") {
    if (!line.length) return;
    const font = this.fonts[face];
    let code = `BT ${color} 0 G ${f2(x)} ${f2(y)} Td`, i = 0;
    while (i < line.length) {
      const mark = Boolean(line[i].mark);
      let run = "";
      for (; i < line.length && Boolean(line[i].mark) === mark; i++) {
        const { c, g, mark: m } = line[i];
        if (mark) { this.marks.add(m); run += m.toString(16).padStart(2, "0"); } else { font.used.set(g, c); run += hex4(g); }
      }
      code += ` /${mark ? "Fs" : face === "b" ? "Fb" : "Fn"} ${size} Tf <${run}> Tj`;
    }
    this.out.push(`${code} ET`);
  }
  text(text, { face = "n", size = 8.5, leading = 11, before = 0, after = 0, keep = 0 } = {}) {
    const lines = this.wrap(text, face, size, this.width);
    if (this.y < this.top) this.y -= before;
    if (this.y - lines.length * leading - after - keep < this.bottom && this.y < this.top) this.#page();
    for (const line of lines) {
      if (this.y - leading < this.bottom) this.#page();
      this.#draw(line, this.left, this.y - size, face, size);
      this.y -= leading;
    }
    this.y -= after;
  }
  // widths: phần của bề rộng trang. Dòng tên cột lặp lại ở mỗi trang; dòng dài hơn một trang được cắt tiếp sang trang sau. title: dòng tiêu đề luôn đi cùng dòng đầu của bảng.
  table(rows, widths, { head = true, title } = {}) {
    const size = 8.5, lead = 11, pad = 3, cols = widths.map((w) => w * this.width);
    const laid = rows.map((row, i) => { const cells = row.map((c, j) => this.wrap(c, head && i === 0 ? "b" : "n", size, cols[j] - 2 * pad)); return { cells, lines: Math.max(1, ...cells.map((c) => c.length)), bold: head && i === 0 }; });
    const tall = (r) => r.lines * lead + 2 * pad;
    const first = tall(laid[0]) + (head && laid[1] ? tall(laid[1]) : 0), room = this.top - this.bottom;
    if (title) this.text(title, { face: "b", size: 10, leading: 13, before: 8, after: 3, keep: Math.min(first, room / 2) });
    const paint = ({ cells, bold }, from, count) => {
      const height = count * lead + 2 * pad;
      if (bold) this.out.push(`0.863 0.902 0.945 rg ${f2(this.left)} ${f2(this.y - height)} ${f2(this.width)} ${f2(height)} re f`);
      let x = this.left;
      cells.forEach((lines, j) => {
        lines.slice(from, from + count).forEach((line, k) => this.#draw(line, x + pad, this.y - pad - size - k * lead, bold ? "b" : "n", size));
        this.out.push(`0.6 G 0.4 w ${f2(x)} ${f2(this.y - height)} ${f2(cols[j])} ${f2(height)} re S`);
        x += cols[j];
      });
      this.y -= height;
    };
    laid.forEach((row, i) => {
      const again = () => { this.#page(); if (head && i) paint(laid[0], 0, laid[0].lines); };
      const whole = room - (head && i ? tall(laid[0]) : 0);
      if (tall(row) <= whole) { if (this.y - tall(row) < this.bottom) again(); paint(row, 0, row.lines); return; }
      for (let from = 0; from < row.lines;) {
        let fit = Math.floor((this.y - this.bottom - 2 * pad) / lead);
        if (fit < 3) { again(); fit = Math.floor((this.y - this.bottom - 2 * pad) / lead); }
        const count = Math.min(fit, row.lines - from);
        paint(row, from, count); from += count;
      }
    });
  }
  async save() {
    this.pages.forEach((out, i) => {
      this.out = out;
      this.#draw(this.wrap(this.line, "n", 8, 1e9)[0], this.left, this.H - 9 * MM, "n", 8, "0.702 0.149 0.118 rg");
      this.#draw(this.wrap(this.foot, "n", 8, 1e9)[0], this.left, 8 * MM, "n", 8);
      const no = this.wrap(`Trang ${i + 1}/${this.pages.length}`, "n", 8, 1e9)[0];
      this.#draw(no, this.W - this.left - (no.reduce((s, x) => s + x.w, 0) * 8) / 1000, 8 * MM, "n", 8);
    });
    const objects = [], enc = new TextEncoder();
    const add = (body) => objects.push(body);                                   // trả về số thứ tự của đối tượng
    const stream = async (data, extra = "") => { const raw = typeof data === "string" ? enc.encode(data) : data, packed = await deflate(raw, "deflate"), body = packed ?? raw; return add([`<< /Length ${body.length}${packed ? " /Filter /FlateDecode" : ""}${extra} >>\nstream\n`, body, "\nendstream"]); };
    const words = (pairs, size) => { // bảng đổi số thứ tự chữ về chữ, để tìm và chép được
      const blocks = []; for (let i = 0; i < pairs.length; i += 100) { const p = pairs.slice(i, i + 100); blocks.push(`${p.length} beginbfchar\n${p.map(([g, c]) => `<${g.toString(16).padStart(size, "0")}> <${utf16(c)}>`).join("\n")}\nendbfchar`); }
      return `/CIDInit /ProcSet findresource begin 12 dict begin begincmap /CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def /CMapName /Adobe-Identity-UCS def /CMapType 2 def 1 begincodespacerange <${"0".repeat(size)}> <${"F".repeat(size)}> endcodespacerange\n${blocks.join("\n")}\nendcmap CMapName currentdict /CMap defineresource pop end end`;
    };
    add(null); add(null);                                                       // 1: danh mục, 2: các trang
    const face = async (font, tag) => {
      const used = [...font.used].sort((a, b) => a[0] - b[0]), k = (n) => Math.round((n * 1000) / font.em), name = `${tag}+${font.name}`, data = font.subset();
      const file = await stream(data, ` /Length1 ${data.length}`), map = await stream(words(used.filter(([g]) => g), 4));
      const about = add(`<< /Type /FontDescriptor /FontName /${name} /Flags 4 /FontBBox [${font.box.map(k).join(" ")}] /ItalicAngle 0 /Ascent ${k(font.up)} /Descent ${k(font.down)} /CapHeight 714 /StemV ${font === this.fonts.b ? 140 : 80} /FontFile2 ${file} 0 R >>`);
      const cid = add(`<< /Type /Font /Subtype /CIDFontType2 /BaseFont /${name} /CIDSystemInfo << /Registry (Adobe) /Ordering (Identity) /Supplement 0 >> /FontDescriptor ${about} 0 R /CIDToGIDMap /Identity /DW 600 /W [${used.map(([g]) => `${g} [${f2(font.advance(g))}]`).join(" ")}] >>`);
      return add(`<< /Type /Font /Subtype /Type0 /BaseFont /${name} /Encoding /Identity-H /DescendantFonts [${cid} 0 R] /ToUnicode ${map} 0 R >>`);
    };
    let fonts = `/Fn ${await face(this.fonts.n, "QAFORM")} 0 R /Fb ${await face(this.fonts.b, "QAFORB")} 0 R`;
    if (this.marks.size) {
      const used = [...this.marks].sort((a, b) => a - b), shapes = [];
      for (const m of used) { const [w, path] = DRAWN[MARKS[m - 1]]; shapes.push(`/m${m} ${await stream(`${w} 0 0 0 ${w} 800 d1 65 w 0 J 0 j ${path}`)} 0 R`); }
      const map = await stream(words(used.map((m) => [m, MARKS[m - 1]]), 2)), last = used.at(-1);
      fonts += ` /Fs ${add(`<< /Type /Font /Subtype /Type3 /FontBBox [0 0 850 800] /FontMatrix [0.001 0 0 0.001 0 0] /CharProcs << ${shapes.join(" ")} >> /Encoding << /Type /Encoding /Differences [${used.map((m) => `${m} /m${m}`).join(" ")}] >> /FirstChar ${used[0]} /LastChar ${last} /Widths [${Array.from({ length: last - used[0] + 1 }, (_, i) => (used.includes(used[0] + i) ? DRAWN[MARKS[used[0] + i - 1]][0] : 0)).join(" ")}] /Resources << >> /ToUnicode ${map} 0 R >>`)} 0 R`;
    }
    const kids = [];
    for (const out of this.pages) { const c = await stream(out.join("\n")); kids.push(add(`<< /Type /Page /Parent 2 0 R /MediaBox [0 0 ${f2(this.W)} ${f2(this.H)}] /Resources << /Font << ${fonts} >> >> /Contents ${c} 0 R >>`)); }
    objects[0] = "<< /Type /Catalog /Pages 2 0 R /Lang (vi) /ViewerPreferences << /DisplayDocTitle true >> >>";
    objects[1] = `<< /Type /Pages /Kids [${kids.map((k) => `${k} 0 R`).join(" ")}] /Count ${kids.length} >>`;
    const info = add(`<< /Title <FEFF${utf16(this.title)}> /Creator (QA-FORM) /Producer (QA-FORM) >>`);
    const parts = [], places = []; let at = 0;
    const write = (x) => { const b = typeof x === "string" ? enc.encode(x) : x; parts.push(b); at += b.length; };
    write("%PDF-1.7\n"); write(new Uint8Array([37, 226, 227, 207, 211, 10]));
    objects.forEach((o, i) => { places.push(at); write(`${i + 1} 0 obj\n`); for (const p of Array.isArray(o) ? o : [o]) write(p); write("\nendobj\n"); });
    const start = at;
    write(`xref\n0 ${objects.length + 1}\n0000000000 65535 f \n${places.map((p) => `${String(p).padStart(10, "0")} 00000 n \n`).join("")}trailer\n<< /Size ${objects.length + 1} /Root 1 0 R /Info ${info} 0 R >>\nstartxref\n${start}\n%%EOF\n`);
    return new Blob(parts, { type: "application/pdf" });
  }
}

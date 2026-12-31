// Xuất dữ liệu tổng hợp: đọc phiếu của cả hai Database, trộn vào một tệp Excel một trang tính (Long Format), tạo ngay tại máy người dùng.
// Tệp chỉ được đưa ra khi số dòng ghi được bằng đúng số dòng hai Database đã đếm, từng loại dòng một. Một bên không trả lời thì không có tệp.
import { DATABASES } from "./config.js";
import { ApiError, call, nudge } from "./router.js";
import { COLUMNS, GROUPS, ROW_TYPES, WORDS } from "./columns.js";
import { CONCLUSION, LEVEL, RESULT, STATUS } from "./ui.js";
import { Book, clean, column, DATE, item, KEEP, NS, Packed, PKG, REL, serial, TOP, xml, zip } from "./xlsx.js";

export const LIMIT = 1048575; // dòng dữ liệu của một trang tính Excel, chưa kể dòng tên cột
const nice = (n) => n.toLocaleString("vi-VN");
export const tooMany = (n) => `Phạm vi này có ${nice(n)} dòng, vượt giới hạn ${nice(LIMIT)} dòng dữ liệu của một trang tính Excel. Hãy thu hẹp khoảng thời gian hoặc bộ lọc. Hệ thống không cắt bớt dữ liệu và không chia thành nhiều trang tính.`;
export const add = (lists) => lists.reduce((sum, rows) => { for (const [k, n] of Object.entries(rows)) sum[k] = (sum[k] ?? 0) + n; return sum; }, {});
const refusal = (text) => new ApiError(text, { status: 400, code: "REFUSED" });

// ------------------------------------------------------------------ đọc dữ liệu
// Phiếu bị sửa trong lúc đọc thì dấu nội dung khác đi: hỏi lại danh sách rồi chỉ đọc lại phiếu đó. Nhờ vậy tệp là đúng một thời điểm của mỗi Database.
export async function collect(filter, name, tell = () => {}, ask = call) {
  const sides = DATABASES.map((db) => ({ db, got: new Map() })), start = Date.now();
  const list = async (s) => { s.list = await ask(s.db, "qaf_dataset_begin", { p: filter, p_name: name, p_ticket: s.list?.ticket ?? null }); };
  const end = (result, more = {}) => Promise.allSettled(sides.filter((s) => s.list).map((s) => ask(s.db, "qaf_dataset_end", { p_ticket: s.list.ticket, p: { result, seconds: Math.round((Date.now() - start) / 100) / 10, ...more } })));
  const both = async () => {
    const answers = await Promise.allSettled(sides.map(list)), wrong = answers.findIndex((a) => a.status === "rejected");
    if (wrong < 0) return;
    const { reason } = answers[wrong];
    throw reason.status === 0 || reason.status >= 500 ? new ApiError(`Không đọc được ${sides[wrong].db.name} nên không tạo tệp: tệp tổng hợp phải có đủ hai Database. Hãy thử lại sau.`, { status: 0 }) : reason;
  };
  const wanted = (s) => s.list.list.filter(([id, , , , , , mark]) => { const g = s.got.get(id); return !g || g.mark !== mark || g.core !== s.list.core_no; });
  const read = async (s, ids) => {
    for (let turn = 0; ; turn++) {
      try {
        const answer = await ask(s.db, "qaf_dataset_rows", { p_ids: ids, p_ticket: s.list.ticket });
        for (const record of answer.records) s.got.set(record.id, { mark: record.mark, core: answer.core_no, text: JSON.stringify(record) });
        return;
      } catch (error) {
        if ((error.status !== 0 && error.status < 500) || turn === 2) throw error; // chỉ đọc, nên gọi lại không sinh thêm gì
        await new Promise((r) => setTimeout(r, 1000 * (turn + 1)));
      }
    }
  };
  try {
    await both();
    for (let round = 0; ; round++) {
      const total = sides.reduce((n, s) => n + s.list.total, 0);
      if (!total) throw refusal("Không có phiếu nào trong phạm vi đã chọn.");
      if (total > LIMIT) throw refusal(tooMany(total));
      if (sides.some((s) => s.list.environment !== sides[0].list.environment || s.list.use !== sides[0].list.use)) throw refusal("Hai Database không cùng môi trường hoặc giai đoạn. Tệp không được tạo; hãy báo quản trị.");
      const same = sides.every((s) => s.list.core_no === sides[0].list.core_no);
      if (same) {
        let done = 0;
        const jobs = sides.flatMap((s) => {
          const lots = []; let lot = [], rows = 0;
          const todo = wanted(s);
          done += s.list.total - todo.reduce((n, e) => n + e[5], 0);
          for (const e of todo) { if (lot.length && (lot.length === 25 || rows + e[5] > 2500)) { lots.push([lot, rows]); lot = []; rows = 0; } lot.push(e[0]); rows += e[5]; }
          if (lot.length) lots.push([lot, rows]);
          return [0, 1].map(async () => { while (lots.length) { const [ids, n] = lots.shift(); await read(s, ids); done += n; if (tell("READ", Math.min(done, total), total) === false) { lots.length = 0; throw refusal("Đã dừng theo yêu cầu."); } } });
        });
        const failed = (await Promise.allSettled(jobs)).find((j) => j.status === "rejected");
        if (failed) throw failed.reason;
        if (sides.every((s) => !wanted(s).length)) break;
      }
      if (round === 5) throw refusal(same ? "Dữ liệu trong phạm vi này đang được sửa liên tục nên chưa chốt được số liệu. Hãy xuất lại sau ít phút." : "Hai Database chưa cùng phiên bản danh mục dùng chung. Hãy xuất lại sau ít phút; nếu vẫn vậy, báo người quản trị xem trang Hệ thống.");
      if (!same) await nudge();
      await both();
    }
  } catch (error) {
    await end(error.code === "REFUSED" ? "REFUSED" : "FAILED", { reason: String(error.message) });
    throw error;
  }
  const order = sides.flatMap((s) => s.list.list.map(([id, received, code, no, , rows]) => ({ id, received, code, no, rows, side: s })))
    .sort((a, b) => (a.received < b.received ? -1 : a.received > b.received ? 1 : a.code < b.code ? -1 : a.code > b.code ? 1 : a.no - b.no));
  return { sides, order, end, environment: sides[0].list.environment, rows: add(sides.map((s) => s.list.rows)), total: sides.reduce((n, s) => n + s.list.total, 0), take: ({ id, side }) => JSON.parse(side.got.get(id).text) };
}

// ------------------------------------------------------------------ ghi trang tính
const PLACE = Object.fromEntries(COLUMNS.map(([key], j) => [key, j]));
const KIND = COLUMNS.map((c) => c[5]);
const LETTER = COLUMNS.map((_, j) => column(j + 1));
const SAMPLE = ["v_text", "v_num", "value_state", "sample_id", "sample_no", "v_pf", "judge"].map((k) => PLACE[k]); // các cột khác nhau giữa những mẫu của một chỉ tiêu
// Excel giữ 15 chữ số có nghĩa; số dài hơn ghi thêm bằng chữ.
const exact = (v) => (v && v.replace(/^-|\./g, "").replace(/^0+|0+$/g, "").length > 15 ? v : null);

class Sheet {
  constructor(name) {
    this.name = name; this.book = new Book(); this.part = new Packed(); this.rows = 1; this.buffer = []; this.length = 0; this.known = new Map();
    const b = this.book;
    this.look = { keep: b.style({ text: true }), d: b.style({ format: DATE }), z: b.style({ format: `${DATE} hh:mm:ss` }), id: b.style({ format: "0" }) };
    const head = COLUMNS.map(([, title, group], j) => `<c r="${LETTER[j]}1" s="${b.style({ bold: true, fill: GROUPS[group][1], wrap: true, middle: true })}" t="s"><v>${this.#string(title)}</v></c>`).join("");
    this.#push(`${TOP}<worksheet ${NS} xmlns:r="${REL}"><sheetViews><sheetView tabSelected="1" workbookViewId="0"><pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/><selection pane="bottomLeft" activeCell="A2" sqref="A2"/></sheetView></sheetViews><sheetFormatPr defaultRowHeight="15"/><cols>${
      COLUMNS.map((c, j) => `<col min="${j + 1}" max="${j + 1}" width="${c[3]}" customWidth="1"/>`).join("")}</cols><sheetData><row r="1" ht="45" customHeight="1">${head}</row>`);
  }
  #string(text) { const s = this.book.strings; if (!s.has(text)) s.set(text, s.size); return s.get(text); }
  #push(text) { this.buffer.push(text); this.length += text.length; }
  // Phần của một ô đứng sau địa chỉ; null: ô trống, không ghi gì (không có giá trị thì không thành số 0).
  cell(j, v) {
    if (v === null || v === undefined || v === "") return null;
    const kind = KIND[j];
    if (kind === "t") {
      let c = this.known.get(v);
      if (c === undefined) {
        const t = clean(v);
        if (t.length > 32767) throw refusal("Có nội dung dài hơn 32.767 ký tự, Excel không chứa được trong một ô.");
        c = t ? `"${KEEP.test(t) ? ` s="${this.look.keep}"` : ""} t="s"><v>${this.#string(t)}</v></c>` : null;
        this.known.set(v, c);
      }
      return c;
    }
    if (kind === "n") {
      const n = String(v);
      if (!/^-?\d+(\.\d+)?$/.test(n)) throw refusal(`Giá trị số không hợp lệ: ${n}`);
      return `"${n.length > 11 && Number.isSafeInteger(v) ? ` s="${this.look.id}"` : ""}><v>${n}</v></c>`; // mã nội bộ của DB02 dài 13 chữ số: không để Excel hiện dạng 1E+12
    }
    if (kind === "d") return `" s="${this.look.d}"><v>${serial(v)}</v></c>`;
    return `" s="${this.look.z}"><v>${(Math.floor(Date.parse(v) / 1000) + 7 * 3600) / 86400 + 25569}</v></c>`; // giờ Việt Nam
  }
  // values: {khóa cột: giá trị} đổi thành các ô, chồng lên base.
  cells(base, values) {
    const out = base ? base.slice() : Array(COLUMNS.length).fill(null);
    for (const [key, v] of Object.entries(values)) { const j = PLACE[key]; if (j !== undefined) out[j] = this.cell(j, v); }
    return out;
  }
  row(cells) {
    const n = ++this.rows;
    let text = `<row r="${n}">`;
    for (let j = 0; j < cells.length; j++) if (cells[j]) text += `<c r="${LETTER[j]}${n}${cells[j]}`;
    this.#push(`${text}</row>`);
  }
  // Nhiều dòng chỉ khác nhau ở các cột SAMPLE: phần chung dựng một lần.
  many(cells, list) {
    const fixed = []; let at = 0;
    for (const place of [...SAMPLE, cells.length]) { let t = ""; for (let j = at; j < place; j++) if (cells[j]) t += `<c r="${LETTER[j]}\0${cells[j]}`; fixed.push(t.split("\0")); at = place + 1; }
    for (const values of list) {
      const n = ++this.rows;
      let text = `<row r="${n}">`;
      for (let k = 0; k < SAMPLE.length; k++) { text += fixed[k].join(n); if (values[k]) text += `<c r="${LETTER[SAMPLE[k]]}${n}${values[k]}`; }
      this.#push(`${text}${fixed[SAMPLE.length].join(n)}</row>`);
    }
  }
  async flush(all = false) {
    if (!all && this.length < 1e6) return false;
    const text = this.buffer.join("");
    this.buffer = []; this.length = 0;
    await this.part.write(text);
    return true;
  }
  async save() {
    const last = `${LETTER.at(-1)}${this.rows}`, long = (kind) => `application/vnd.openxmlformats-officedocument.spreadsheetml.${kind}+xml`, part = (path, kind) => `<Override PartName="${path}" ContentType="${long(kind)}"/>`;
    this.#push(`</sheetData><autoFilter ref="A1:${last}"/><legacyDrawing r:id="rId2"/></worksheet>`);
    await this.flush(true);
    const strings = new Packed();
    await strings.write(`${TOP}<sst ${NS} uniqueCount="${this.book.strings.size}">`);
    const texts = [...this.book.strings.keys()];
    for (let i = 0; i < texts.length; i += 5000) await strings.write(texts.slice(i, i + 5000).map(item).join(""));
    await strings.write("</sst>");
    // Lời giải thích hiện khi đưa chuột vào tên cột.
    const notes = COLUMNS.map((c, j) => `<comment ref="${LETTER[j]}1" authorId="0" shapeId="0"><text><t xml:space="preserve">${xml(`${GROUPS[c[2]][0]}. ${c[4]}`)}</t></text></comment>`).join("");
    const shapes = COLUMNS.map((_, j) => `<v:shape id="_x0000_s${1025 + j}" type="#_x0000_t202" style="position:absolute;margin-left:59.25pt;margin-top:1.5pt;width:240pt;height:82.5pt;z-index:1;visibility:hidden" fillcolor="#ffffe1" o:insetmode="auto"><v:fill color2="#ffffe1"/><v:shadow color="black" obscured="t"/><v:path o:connecttype="none"/><v:textbox style="mso-direction-alt:auto"><div style="text-align:left"></div></v:textbox><x:ClientData ObjectType="Note"><x:MoveWithCells/><x:SizeWithCells/><x:AutoFill>False</x:AutoFill><x:Row>0</x:Row><x:Column>${j}</x:Column></x:ClientData></v:shape>`).join("");
    return zip([
      ["[Content_Types].xml", `${TOP}<Types xmlns="${PKG}/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Default Extension="vml" ContentType="application/vnd.openxmlformats-officedocument.vmlDrawing"/>${
        part("/xl/workbook.xml", "sheet.main")}${part("/xl/worksheets/sheet1.xml", "worksheet")}${part("/xl/styles.xml", "styles")}${part("/xl/sharedStrings.xml", "sharedStrings")}${part("/xl/comments1.xml", "comments")}</Types>`],
      ["_rels/.rels", `${TOP}<Relationships xmlns="${PKG}/relationships"><Relationship Id="rId1" Type="${REL}/officeDocument" Target="xl/workbook.xml"/></Relationships>`],
      ["xl/workbook.xml", `${TOP}<workbook ${NS} xmlns:r="${REL}"><sheets><sheet name="${xml(this.name)}" sheetId="1" r:id="rId1"/></sheets><definedNames><definedName name="_xlnm._FilterDatabase" localSheetId="0" hidden="1">'${xml(this.name)}'!$A$1:$${LETTER.at(-1)}$${this.rows}</definedName></definedNames></workbook>`],
      ["xl/_rels/workbook.xml.rels", `${TOP}<Relationships xmlns="${PKG}/relationships"><Relationship Id="rId1" Type="${REL}/worksheet" Target="worksheets/sheet1.xml"/><Relationship Id="rId2" Type="${REL}/styles" Target="styles.xml"/><Relationship Id="rId3" Type="${REL}/sharedStrings" Target="sharedStrings.xml"/></Relationships>`],
      ["xl/worksheets/sheet1.xml", await this.part.end()],
      ["xl/worksheets/_rels/sheet1.xml.rels", `${TOP}<Relationships xmlns="${PKG}/relationships"><Relationship Id="rId1" Type="${REL}/comments" Target="../comments1.xml"/><Relationship Id="rId2" Type="${REL}/vmlDrawing" Target="../drawings/vmlDrawing1.vml"/></Relationships>`],
      ["xl/comments1.xml", `${TOP}<comments ${NS}><authors><author>QA-FORM</author></authors><commentList>${notes}</commentList></comments>`],
      ["xl/drawings/vmlDrawing1.vml", `<xml xmlns:v="urn:schemas-microsoft-com:vml" xmlns:o="urn:schemas-microsoft-com:office:office" xmlns:x="urn:schemas-microsoft-com:office:excel"><o:shapelayout v:ext="edit"><o:idmap v:ext="edit" data="1"/></o:shapelayout><v:shapetype id="_x0000_t202" coordsize="21600,21600" o:spt="202" path="m,l,21600r21600,l21600,xe"><v:stroke joinstyle="miter"/><v:path gradientshapeok="t" o:connecttype="rect"/></v:shapetype>${shapes}</xml>`],
      ["xl/styles.xml", this.book.styleSheet()],
      ["xl/sharedStrings.xml", await strings.end()],
    ]);
  }
}

// ------------------------------------------------------------------ một phiếu thành các dòng
function put(sheet, v, environment, count) {
  const row = (type, base, values) => { count[type] += 1; sheet.row(sheet.cells(base, { ...values, row_type: type })); };
  const base = sheet.cells(null, { ...v.b, data_class: environment, record_use: WORDS.record_use[v.b.record_use], status: STATUS[v.b.status], final: CONCLUSION[v.b.final] });
  const scope = { lot_scope: v.w.lot_scope, lot_mode: v.w.lot_mode }, whole = sheet.cells(base, { ...v.s, ...v.w });
  row("RECORD", base, { ...v.s, ...v.r, ...scope, v_text: exact(v.r.received_qty), std_state: WORDS.std_state[v.r.std_state], suggested: CONCLUSION[v.r.suggested] });
  for (const l of v.l) row("LOT", base, { ...l, ...scope, v_text: exact(l.lot_qty) });
  for (const f of v.f) {
    const has = [f.v_text, f.v_num, f.v_date].some((x) => x !== undefined && x !== "");
    row("FIELD", base, { ...f, source: WORDS.source[f.src], data_type: WORDS.data_type[f.type], ...(f.type === "decimal" ? { v_text: exact(f.v_num) } : {}), value_state: has ? "Có giá trị" : f.src === "i" ? "Chưa nhập" : "Không có dữ liệu" });
  }
  for (const i of v.i) {
    const who = sheet.cells(whole, { ind_id: i.ind_id, ind_code: i.ind_code, ind_name: i.ind_name, cond_type: WORDS.cond_type[i.cond_type], unit: i.unit, lower: i.lower, upper: i.upper, lower_op: i.lower_op, upper_op: i.upper_op });
    row("INDICATOR", who, { ...i, cond_type: WORDS.cond_type[i.cond_type], unit_state: WORDS.unit_state[i.unit_state], entered: i.cells.filter((c) => c[1] === "ENTERED").length, na: i.cells.filter((c) => c[1] === "NA").length, result: RESULT[i.result] ?? i.result });
    if (!i.cells.length) continue;
    count.SAMPLE += i.cells.length;
    sheet.many(sheet.cells(who, { row_type: "SAMPLE" }), i.cells.map(([no, state, num, pf, judge]) =>
      [exact(num), num, WORDS.value_state[state], `${i.ir}_${no}`, no, WORDS.judge[pf], WORDS.no_judge[state] ?? WORDS.judge[judge] ?? "Chưa đánh giá được"].map((x, k) => sheet.cell(SAMPLE[k], x))));
  }
  for (const c of v.c) row("CONDITION", whole, { ...c, cond_type: WORDS.cond_type.CONDITION_LOT, result: c.result === "INCOMPLETE" ? "Chưa chọn" : RESULT[c.result] ?? c.result });
  for (const e of v.e) row("WORKFLOW", base, { ...e, event_level: LEVEL[e.event_level], event_from: STATUS[e.event_from], event_to: STATUS[e.event_to] });
}

export async function writeSheet(data, tell = () => {}) {
  const sheet = new Sheet("Du lieu kiem tra"), count = Object.fromEntries(ROW_TYPES.map(([k]) => [k, 0]));
  for (const entry of data.order) {
    const before = sheet.rows;
    put(sheet, data.take(entry), data.environment, count);
    if (sheet.rows - before !== entry.rows) throw refusal(`Phiếu ${entry.code} ghi được ${sheet.rows - before} dòng, Database báo ${entry.rows} dòng. Tệp không được phát hành; hãy báo quản trị.`);
    if (await sheet.flush()) {
      if (tell("WRITE", sheet.rows - 1, data.total) === false) throw refusal("Đã dừng theo yêu cầu.");
      await new Promise((r) => setTimeout(r)); // nhường cho màn hình vẽ tiến độ
    }
  }
  if (sheet.rows - 1 !== data.total || ROW_TYPES.some(([k]) => count[k] !== data.rows[k])) throw refusal(`Số dòng ghi được (${nice(sheet.rows - 1)}) khác số dòng trong hai Database (${nice(data.total)}). Tệp không được phát hành; hãy báo quản trị.`);
  tell("PACK", data.total, data.total);
  return sheet.save();
}

const stamp = (d = new Date()) => new Date(d.getTime() + 7 * 3600000).toISOString().replace(/\D/g, "").slice(0, 14); // giờ Việt Nam
export const fileName = (environment, use) => { const t = stamp(); return `QA-FORM_${environment}${use === "UAT" ? "_UAT" : ""}_du_lieu_tong_hop_${t.slice(0, 8)}_${t.slice(8)}.xlsx`; };

export async function makeDataset(filter, environment, use, tell, ask = call) {
  const name = fileName(environment, use), data = await collect(filter, name, tell, ask);
  try {
    if (data.environment !== environment) throw refusal("Môi trường của Database đã đổi. Hãy tải lại trang.");
    const blob = await writeSheet(data, tell);
    await data.end("OK", { rows: data.total, bytes: blob.size });
    return { name, blob, data };
  } catch (error) {
    await data.end(error.code === "REFUSED" ? "REFUSED" : "FAILED", { reason: String(error.message) });
    throw error;
  }
}

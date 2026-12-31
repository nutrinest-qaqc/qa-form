// Một phiếu thành tệp Excel hoặc PDF. Database trả về nội dung và ghi nhật ký đã xuất; tệp được tạo tại máy người dùng, không lưu ở máy chủ nào.
import { CONCLUSION, LEVEL, RESULT, STATUS, day, rev, time } from "./ui.js";
import { call, dbOf, split } from "./router.js";
import { Book } from "./xlsx.js";
import { Pdf } from "./pdf.js";

const LINE = { TEST: "DỮ LIỆU THỬ NGHIỆM (FAKE) — không phải hồ sơ chất lượng thật", UAT: "REAL — UAT — CHƯA VẬN HÀNH CHÍNH THỨC — Kết luận của phiếu UAT không dùng để quyết định lô hàng chính thức.", OFFICIAL: "HỒ SƠ CHÍNH THỨC (REAL)" };
const ESIGN = "Xác nhận điện tử nội bộ bằng tài khoản và thời gian hệ thống (không phải chữ ký số pháp lý, không có ảnh chữ ký).";
const RESULT_HEAD = ["STT", "Chỉ tiêu", "Tiêu chuẩn", "Kế hoạch lấy mẫu", "Kết quả kiểm tra", "Số không phù hợp", "Kết luận"];
const LOT_HEAD = ["Dòng lô", "Ngày sản xuất", "Số lô tự động", "Số lô nhà sản xuất", "Số lượng lô", "Hạn sử dụng"];

const num = (n, unit = "") => (n === null || n === undefined ? unit : { n: String(n), unit });
const typed = ([kind, v, more]) => (kind === "d" ? { d: v } : kind === "n" ? num(v, more) : kind === "w" ? `${v} — ${time(more)}` : v);
export const words = (v) => (v === null || v === undefined ? "" : typeof v === "string" ? v : v.d ? day(v.d) : v.z ? time(v.z) : `${v.n} ${v.unit ?? ""}`.trim());
const shown = ([, state, n, pf]) => (state === "ENTERED" ? n ?? RESULT[pf] ?? pf ?? "" : state === "NA" ? "N/A" : "");

// [1, 2, 3, 7] thành “1–3, 7”.
function ranges(list) {
  const out = [];
  for (const n of list) { const last = out.at(-1); if (last && n === last[1] + 1) last[1] = n; else out.push([n, n]); }
  return out.map(([a, b]) => (a === b ? `${a}` : b === a + 1 ? `${a}, ${b}` : `${a}–${b}`)).join(", ");
}
// Chỉ tiêu đo: đủ mọi giá trị theo thứ tự mẫu. Chỉ tiêu Đạt / Không đạt: số lượng và số thứ tự các mẫu ngoại lệ.
export function resultText({ cells, numeric }) {
  if (!cells.length) return "Chưa có ô nhập";
  if (numeric) return cells.map((c) => shown(c) || "—").join("; ");
  const pick = (test) => cells.filter(test).map(([no]) => no);
  return [["Đạt", pick(([, s, , v]) => s === "ENTERED" && v === "PASS")], ["Không đạt", pick(([, s, , v]) => s === "ENTERED" && v === "FAIL")], ["Chưa kiểm tra", pick(([, s]) => s === "EMPTY")], ["N/A", pick(([, s]) => s === "NA")]]
    .filter(([, nos]) => nos.length).map(([label, nos]) => `${label}: ${nos.length}/${cells.length} mẫu${label === "Đạt" ? "" : ` (mẫu số ${ranges(nos)})`}`).join("\n");
}

// Nội dung dùng chung cho cả hai loại tệp.
export function content(v) {
  const c = v.conclusion;
  const standard = (i) => (i.standard === null ? "Chưa có tiêu chuẩn" : i.standard + (i.unit && i.numeric ? ` ${i.unit}` : ""));
  return {
    line: LINE[v.data_use] ?? v.data_use, title: `${v.form.title.toUpperCase()}`, head: v.head.map(([label, value]) => [label, typed(value)]),
    lotTitle: v.lots ? `Thông tin lô sản xuất — Tổng số lô: ${v.lots.rows.length} · Tổng số lượng: ${v.lots.total}` : null,
    lots: v.lots?.rows.map(([no, made, auto, own, qty, unit, end]) => [num(no), made ? { d: made } : "—", auto || "—", own || "—", qty === null ? "—" : num(qty, unit ?? ""), end ? { d: end } : "—"]),
    results: v.indicators.map((i, k) => [num(k + 1), i.name, standard(i), i.plan, resultText(i), i.defects === null ? null : num(i.defects), RESULT[i.result] ?? i.result]),
    samples: v.indicators.map((i, k) => [num(k + 1), i.name, standard(i), i.plan, i.numeric ? i.unit : "", ...i.cells.map((cell) => (cell[1] === "ENTERED" && cell[2] !== null ? num(cell[2]) : shown(cell) || "Chưa kiểm tra"))]),
    conditions: v.conditions.map(([label, result]) => [label, RESULT[result] ?? result]),
    conclusion: [
      ["Đề xuất của hệ thống", (CONCLUSION[c.suggested] ?? "Không đề xuất") + (c.note ? ` — ${c.note}` : "")], ["Kết luận chính thức", CONCLUSION[c.final] ?? "Chưa có"], ["Lý do", c.reason ?? ""], ["Điều kiện (tạm chấp nhận)", c.conditions ?? ""],
      ...(c.final === "PARTIAL" ? [["Tổng số lượng lô", num(c.total)], ["Số lượng được chấp nhận", num(c.accepted)], ["Số lượng không được chấp nhận", num(c.rejected)], ["Phạm vi áp dụng", c.scope ?? ""], ["Điều kiện sử dụng", c.use ?? ""]] : []),
      ...(c.by ? [["Người chọn kết luận", `${c.by} — ${time(c.at)}`]] : []),
    ],
    confirms: v.confirms,
  };
}

export async function recordXlsx(v) {
  const d = content(v), book = new Book(), red = { bold: true, color: "B3261E" };
  const s = book.sheet(v.form.code.replace(/[[\]:*?/\\]/g, "").slice(0, 31) || "Phieu", [24, 42, 30, 34, 48, 18, 18, 30]);
  s.put(1, 1, d.line, red);
  s.put(2, 1, `${d.title} — ${v.label}`, { bold: true, size: 14 });
  let r = s.table(4, ["Thông tin", "Giá trị"], d.head, true);
  if (d.lots) {
    s.put(r, 1, d.lotTitle, { bold: true });
    r = s.table(r + 1, LOT_HEAD, d.lots, true);
  }
  r = s.table(r, RESULT_HEAD, d.results);
  r = s.table(r, ["Điều kiện đóng gói, vận chuyển", "Kết quả"], d.conditions);
  r = s.table(r, ["Kết luận", "Nội dung"], d.conclusion, true);
  r = s.table(r, ["Cấp", "Người xác nhận", "Họ tên", "Vai trò", "Giờ hệ thống", "Hành động", "Nhận xét", "SHA256 nội dung hồ sơ"], d.confirms.map((c) => [LEVEL[c.level], c.user, c.name, c.role, { z: c.at }, c.action, c.comment, `${c.sha}…`]));
  s.put(r, 1, ESIGN);
  s.put(r + 1, 1, `Xuất lúc ${time(v.at)} — tệp không được lưu trên máy chủ.`);
  const most = Math.max(1, ...v.indicators.map((i) => i.cells.length));
  const t = book.sheet("Chi tiết mẫu", [6, 38, 30, 34, 10, ...Array(most).fill(12)], "C5");
  t.put(1, 1, d.line, red);
  t.put(2, 1, `Chi tiết từng mẫu — ${v.label}`, { bold: true, size: 12 });
  t.table(4, ["STT", "Chỉ tiêu", "Tiêu chuẩn", "Kế hoạch lấy mẫu", "Đơn vị", ...Array.from({ length: most }, (_, k) => `Mẫu ${k + 1}`)], d.samples.map((row) => [...row, ...Array(most + 5 - row.length).fill(null)]));
  return book.save();
}

export async function recordPdf(v, fonts) {
  const d = content(v), pdf = new Pdf({ title: v.label, line: d.line, foot: `${v.label} — xuất ${time(v.at)}`, fonts });
  pdf.text(`${d.title} (${v.form.code}) — ${v.label}`, { face: "b", size: 13, leading: 16, after: 4 });
  const half = Math.ceil(d.head.length / 2), rows = d.head.map(([label, value]) => [label, words(value)]), text = (list) => list.map((row) => row.map(words));
  pdf.table(rows.slice(0, half).map((row, k) => [...row, ...(rows[k + half] ?? ["", ""])]), [0.17, 0.33, 0.17, 0.33], { head: false });
  if (d.lots) pdf.table([LOT_HEAD, ...text(d.lots)], [0.1, 0.17, 0.16, 0.23, 0.17, 0.17], { title: d.lotTitle });
  pdf.table([RESULT_HEAD, ...text(d.results).map((row) => row.map((x, j) => (j === 5 ? x || "—" : x)))], [0.05, 0.17, 0.16, 0.17, 0.27, 0.09, 0.09], { title: "Kết quả kiểm tra các chỉ tiêu" });
  pdf.table([["Điều kiện", "Kết quả"], ...d.conditions], [0.8, 0.2], { title: "Điều kiện đóng gói, vận chuyển" });
  pdf.table(text(d.conclusion), [0.3, 0.7], { head: false, title: "Kết luận" });
  pdf.table([["Cấp", "Người xác nhận", "Vai trò", "Giờ hệ thống", "Hành động", "Nhận xét"], ...d.confirms.map((c) => [LEVEL[c.level], `${c.name} (${c.user})`, c.role, time(c.at), c.action, c.comment])], [0.12, 0.24, 0.16, 0.18, 0.1, 0.2], { title: "Xác nhận điện tử 3 cấp" });
  pdf.text(ESIGN, { size: 7.5, leading: 9.5, before: 6 });
  return pdf.save();
}

// Phông chữ chỉ tải khi in PDF lần đầu, sau đó dùng lại.
let fonts = null;
export const setFonts = (given) => { fonts = Promise.resolve(given); }; // trình đọc ngoại tuyến mang sẵn phông chữ trong tệp
export const loadFonts = () => (fonts ??= Promise.all(["Regular", "Bold"].map(async (name) => {
  const answer = await fetch(new URL(`fonts/NotoSans-${name}.ttf`, import.meta.url));
  if (!answer.ok) throw new Error("Không tải được phông chữ để tạo PDF. Hãy thử lại.");
  return answer.arrayBuffer();
})).then(([regular, bold]) => ({ regular, bold })).catch((error) => { fonts = null; throw error instanceof TypeError ? new Error("Không tải được phông chữ để tạo PDF. Hãy thử lại.") : error; }));

export async function makeFile(id, format) {
  const ready = format === "pdf" ? await loadFonts() : null; // tải trước, để không ghi nhật ký cho một lần xuất hỏng
  const v = await call(dbOf(id), "qaf_record_export", { p_id: id, p_format: format });
  return { name: `${v.code}_${rev(v.rev)}.${format}`, blob: format === "pdf" ? await recordPdf(v, ready) : await recordXlsx(v), v };
}

// Đưa tệp vừa tạo cho trình duyệt tải về.
export function hand(name, blob) {
  const link = Object.assign(document.createElement("a"), { href: URL.createObjectURL(blob), download: name });
  document.body.append(link);
  link.click();
  link.remove();
  setTimeout(() => URL.revokeObjectURL(link.href), 60000);
  return name;
}

export async function download(id, format) {
  const { name, blob } = await makeFile(id, format);
  return hand(name, blob);
}

// ------------------------------------------------------------------ danh sách phiếu đang lọc
export const LIST_MOST = 2000;
const LIST_HEAD = ["Mã phiếu", "Revision", "Ngày nhận", "Ngày kiểm tra", "Nhà máy", "Biểu mẫu", "Bao bì / nguyên liệu", "Nhà cung cấp", "Nhà sản xuất", "Lô", "Số lượng", "Kết luận", "Trạng thái", "Người lập", "Cập nhật"];

export async function listXlsx({ use, form, rows }) {
  const book = new Book(), s = book.sheet("Danh sách IQC", [22, 9, 12, 12, 18, 12, 26, 26, 26, 16, 18, 18, 14, 16, 20], "A4");
  s.put(1, 1, LINE[use], { bold: true, color: "B3261E" });
  s.put(2, 1, `Biểu mẫu: ${form}`);
  s.table(3, LIST_HEAD, rows.map((r) => [r.code, rev(r.rev), { d: r.received }, r.inspected ? { d: r.inspected } : null, r.factory, r.form, r.object, r.supplier, r.manufacturer, r.lots, num(r.qty, r.unit ?? ""), CONCLUSION[r.final], STATUS[r.status], r.author, { z: r.updated }]));
  return book.save();
}

export async function listPdf({ use, form, rows, at }, fonts) {
  const pdf = new Pdf({ title: "Danh sách IQC", line: LINE[use], foot: `Danh sách IQC — xuất ${time(at)}`, fonts, wide: true });
  pdf.text(`Danh sách phiếu kiểm tra IQC (${form})`, { face: "b", size: 13, leading: 16, after: 4 });
  pdf.table([["Mã phiếu", "Ngày nhận", "Nhà máy", "Bao bì / nguyên liệu", "Nhà cung cấp", "Lô", "SL", "Kết luận", "Trạng thái", "Người lập"],
    ...rows.map((r) => [`${r.code} ${rev(r.rev)}`, day(r.received), r.factory, r.object, r.supplier ?? "", r.lots, `${r.qty ?? ""} ${r.unit ?? ""}`.trim(), CONCLUSION[r.final] ?? "", STATUS[r.status], r.author])], [0.13, 0.07, 0.1, 0.14, 0.14, 0.09, 0.07, 0.1, 0.08, 0.08]);
  return pdf.save();
}

// ids: các phiếu theo đúng thứ tự đang xem, lẫn của cả hai Database. Mỗi Database ghi một dòng nhật ký cho phần của mình.
export async function makeList(ids, format, { form = "", filters = "" } = {}) {
  const ready = format === "pdf" ? await loadFonts() : null;
  const answers = await Promise.all(split(ids).map(([db, own]) => call(db, "qaf_records_export", { p_ids: own, p_format: format, p_filters: filters })));
  const all = new Map(answers.flatMap((a) => a.rows.map((r) => [r.id, r]))), rows = ids.map((id) => all.get(id));
  if (rows.some((r) => !r)) throw new Error("Danh sách vừa thay đổi. Hãy lọc lại rồi xuất.");
  const { use, at, titles } = answers[0], v = { use, at, rows, form: form ? `${form} — ${titles[form] ?? ""}` : "tất cả biểu mẫu IQC" };
  return { name: `IQC_danh_sach_${day(new Date(Date.now() + 7 * 3600000).toISOString()).split("/").reverse().join("")}.${format}`, blob: format === "pdf" ? await listPdf(v, ready) : await listXlsx(v), v };
}

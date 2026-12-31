// Trình đọc ngoại tuyến: mở gói lưu trữ (.qafa) bằng tệp khóa, xem như trên trang Web. Chỉ đọc, không cần mạng, không cần Database.
import { usePack } from "./reader_router.js";
import { readKey, readPack } from "./pack.js";
import { historyPage, recordPage } from "./record.js";
import { makeDataset } from "./dataset.js";
import { hand } from "./export.js";

import { $, badge, button, CONCLUSION, dateBox, day, field, fill, h, isoOf, lines, say, select, STATUS, table, time } from "./ui.js";

const main = $("main"), nice = (n) => Number(n).toLocaleString("vi-VN");
const USE = { TEST: "Phiếu thử nghiệm", UAT: "Phiếu UAT", OFFICIAL: "Phiếu chính thức" };
let pack = null, filter = {}, shown = 50, turn = 0;

// ------------------------------------------------------------------ mở gói
// Phần chi tiết của từng Revision nằm trong Blob, chỉ đọc ra khi mở: gói lớn không chiếm hết bộ nhớ.
export async function load(file, keys, tell) {
  const p = { name: file.name, manifest: null, records: new Map(), refs: {}, chosen: [], entries: [] };
  const { head, end } = await readPack(file, keys, (x, top) => {
    if (top.kind !== "ARCHIVE") throw new Error("Đây là bản sao lưu. Trình đọc chỉ mở gói lưu trữ (.qafa).");
    if (x.t === "manifest") p.manifest = x;
    else if (x.t === "ref") p.refs[x.tab] = x.rows.length;
    else if (x.t === "record") for (const r of x.revs) {
      const { page, history, file: export_, data, ...entry } = r;
      p.records.set(r.id, { entry, blob: new Blob([JSON.stringify({ page, history, file: export_, data })]) });
      p.entries.push(entry);
    }
  }, tell);
  if (!p.manifest || p.manifest.pack_id !== head.pack_id || (end.counts.iqc_record ?? 0) !== p.entries.length) throw new Error("Gói thiếu nội dung. Không dùng gói này.");
  p.key = head.key_id; p.counts = end.counts;
  p.entries.sort((a, b) => (a.row.received !== b.row.received ? (a.row.received > b.row.received ? -1 : 1) : a.row.code !== b.row.code ? (a.row.code > b.row.code ? -1 : 1) : b.rev - a.rev));
  return p;
}
function openPage(note = "") {
  usePack(pack = null); filter = {};
  const file = h("input", { type: "file", accept: ".qafa" }), key = h("input", { type: "file", accept: ".qafkey", multiple: true }), bar = h("progress", { hidden: true, class: "wide" }), wrong = h("p", { class: "bad", role: "alert" }, note);
  fill(main, h("section", { class: "card narrow" }, h("h1", {}, "Mở gói lưu trữ"), field("Gói lưu trữ (.qafa) *", file), field("Tệp khóa (.qafkey) *", key), bar, wrong, h("p", { class: "buttons" }, button("Mở gói", async () => {
    wrong.textContent = "";
    try {
      if (!file.files[0]) throw new Error("Hãy chọn gói lưu trữ.");
      if (!key.files.length) throw new Error("Hãy chọn tệp khóa.");
      bar.hidden = false;
      const keys = await Promise.all([...key.files].map(readKey));
      usePack(pack = await load(file.files[0], keys, (a, b) => { bar.max = b; bar.value = a; }));
      shown = 50; location.hash = "#/list"; await route();
    } catch (error) { wrong.textContent = error.message; } finally { bar.hidden = true; }
  }))), h("p", { class: "help" }, "Mọi thứ diễn ra trên máy này. Trình đọc không kết nối mạng và không sửa gói."));
}

// ------------------------------------------------------------------ danh sách
const flat = (t) => String(t ?? "").normalize("NFD").replace(/[\u0300-\u036f]/g, "").replace(/đ/g, "d").replace(/Đ/g, "D").toLowerCase();
export function pick(p, f) {
  const q = flat(f.q).split(/\s+/).filter(Boolean);
  return p.entries.filter((e) => {
    const at = e.row.inspected ?? e.row.received;
    if (!f.all && !e.current || f.from && at < f.from || f.to && at > f.to || f.factory && e.row.factory !== f.factory || f.form && e.row.form !== f.form || f.status && e.row.status !== f.status || f.final && e.final !== f.final) return false;
    if (!q.length) return true;
    const text = flat([e.row.record, e.row.object, e.row.supplier, e.row.lots].join(" "));
    return q.every((w) => text.includes(w));
  });
}
function listPage(target) {
  const m = pack.manifest, values = (key) => [["", "Tất cả"], ...[...new Set(pack.entries.map((e) => e.row[key]))].sort((a, b) => a.localeCompare(b, "vi")).map((v) => [v, v])];
  const box = h("div"), typed = (key, el, get = () => el.value) => { el.addEventListener("input", () => { filter[key] = get(); shown = 50; draw(); }); return el; };
  const date = (key) => { const el = dateBox(filter[key] ?? "", { oninput: () => { filter[key] = isoOf(el.querySelector(".qdate").value); shown = 50; draw(); } }); return el; };
  const bar = h("progress", { hidden: true, class: "wide" });
  const draw = () => {
    const list = pick(pack, filter);
    fill(box, h("p", { class: "count" }, `${nice(list.length)} ${filter.all ? "Revision" : "phiếu"}`),
      list.length ? table(["Phiếu", "Ngày nhận", "Ngày kiểm tra", "Nhà máy", "Biểu mẫu", "Đối tượng", "Nhà cung cấp", "Lô", "Kết luận", "Trạng thái"], list.slice(0, shown).map((e) => h("tr", { class: e.current ? "" : "old" }, h("td", { class: "code" }, h("a", { href: `#/record/${e.id}` }, e.row.record)), h("td", {}, day(e.row.received)), h("td", {}, day(e.row.inspected)), h("td", {}, e.row.factory), h("td", {}, e.row.form), h("td", {}, e.row.object), h("td", {}, e.row.supplier ?? "—"), h("td", {}, e.row.lots ?? "—"), h("td", {}, e.row.conclusion ?? "—"), h("td", {}, badge(e.row.status))))) : h("p", { class: "empty" }, "Không có phiếu nào khớp."),
      list.length > shown ? button(`Xem thêm (còn ${nice(list.length - shown)})`, () => { shown += 200; draw(); }, { class: "plain" }) : null);
  };
  fill(target, h("section", { class: "card" }, h("h1", {}, "Hồ sơ trong gói"), h("p", {}, h("b", {}, pack.name), ` · ${m.environment === "FAKE" ? "DỮ LIỆU GIẢ" : "Dữ liệu thật"} · ${USE[m.use] ?? m.use}`),
    h("details", {}, h("summary", {}, `Lập lúc ${time(m.made_at)} bởi ${m.by}: ${nice(pack.counts.records)} phiếu, ${nice(pack.entries.length)} Revision`), h("dl", {}, [...m.scope, ["Mã gói", m.pack_id], ["Mã khóa", pack.key], ...m.sources.map((s) => [`Nguồn ${s.db}`, `${s.instance}, danh mục bản ${s.core_no ?? "—"}, đọc lúc ${time(s.at)}`]), ...m.merged.map((x) => ["Gói nguồn", `${x.name}, mã ${x.pack_id}`]), ["Kết quả mẫu", nice(pack.counts.iqc_sample_result ?? 0)], ["Dòng nhật ký", nice(pack.counts.audit_log ?? 0)], ["Tình trạng", "Nguyên vẹn: đã kiểm toàn bộ gói khi mở"]].map(([a, b]) => [h("dt", {}, a), h("dd", {}, b)]))),
    h("div", { class: "fields" }, field("Mã phiếu, số lô, đối tượng, nhà cung cấp", typed("q", h("input", { type: "search", value: filter.q ?? "" }))), field("Ngày kiểm tra từ", date("from")), field("đến", date("to")), field("Nhà máy", typed("factory", select(values("factory"), filter.factory))), field("Biểu mẫu", typed("form", select(values("form"), filter.form))),
      field("Kết luận", typed("final", select([["", "Tất cả"], ...Object.entries(CONCLUSION)], filter.final))), field("Trạng thái", typed("status", select([["", "Tất cả"], ...["APPROVED", "SUPERSEDED", "CANCELLED"].map((k) => [k, STATUS[k]])], filter.status))), field("Revision", typed("all", select([["", "Bản hiện hành"], ["1", "Mọi Revision"]], filter.all)))),
    bar, h("p", { class: "buttons" }, button("Xuất dữ liệu tổng hợp (Excel)", async () => {
      pack.chosen = pick(pack, filter).map((e) => e.id);
      if (!pack.chosen.length) throw new Error("Không có phiếu nào để xuất.");
      bar.hidden = false;
      try {
        const { name, blob, data } = await makeDataset({}, m.environment, m.use, (_, a, b) => { bar.max = b; bar.value = a; });
        hand(name, blob); say(`Đã tạo ${name}: ${nice(data.total)} dòng của ${nice(pack.chosen.length)} Revision.`);
      } finally { bar.hidden = true; }
    }, { class: "plain" }))), box);
  draw();
}

// ------------------------------------------------------------------ điều hướng
async function route() {
  if (!pack) return openPage();
  const [page, id, part] = location.hash.slice(2).split("/"), mine = ++turn, target = h("div");
  fill($("top"), h("nav", {}, h("a", { href: "#/list" }, "Danh sách phiếu"), button("Đóng, mở gói khác", () => { location.hash = ""; openPage(); $("top").hidden = true; }, { class: "link" })));
  $("top").hidden = false;
  try {
    if (page === "record" && part === "history") await historyPage(target, id);
    else if (page === "record") { fill(main); await recordPage(main, id); return; }
    else listPage(target);
    if (mine === turn) fill(main, target);
  } catch (error) { if (mine === turn) fill(main, h("p", { class: "bad" }, lines(error).join(" "))); }
}
addEventListener("hashchange", () => route());
openPage();

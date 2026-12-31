// Dashboard gộp hai Database. Mỗi Database trả số đếm và tổng; ở đây cộng lại rồi mới tính tỷ lệ và trung bình. Bấm vào một con số thì mở đúng các phiếu đó.
import { DATABASES } from "./config.js";
import { call } from "./router.js";
import { known, loadChoices } from "./lists.js";
import { CONCLUSION, dateBox, day, field, fill, h, isoOf, partial, say, select, STATUS } from "./ui.js";

const RESULTS = Object.keys(CONCLUSION);
const COUNTS = ["n", "done", ...RESULTS, "NONE"];
const FILTERS = ["from", "to", "by", "factory", "object", "supplier", "form"];
const MOST = 12; // số dòng hiện sẵn của mỗi bảng
const num = (n) => n.toLocaleString("vi-VN");
export const percent = (part, whole) => (whole ? `${((part * 100) / whole).toLocaleString("vi-VN", { maximumFractionDigits: 1 })}%` : "—");

// Cộng kết quả của hai Database. Cùng một danh mục ở hai bên có cùng số nội bộ.
export function merge(parts) {
  const zero = () => Object.fromEntries(COUNTS.map((k) => [k, 0]));
  const add = (to, from) => { for (const k of COUNTS) to[k] += from[k] ?? 0; return to; };
  const group = (dim, key) => {
    const all = new Map();
    for (const row of parts.flatMap((p) => p[dim])) {
      const id = row[key] ?? "";
      if (!all.has(id)) all.set(id, { ...row, ...zero() });
      add(all.get(id), row);
    }
    return [...all.values()];
  };
  const status = {};
  for (const p of parts) for (const [k, n] of Object.entries(p.status)) status[k] = (status[k] ?? 0) + n;
  const most = (a, b) => b.n - a.n || String(a.code ?? "").localeCompare(String(b.code ?? ""));
  return { status, all: parts.reduce((sum, p) => add(sum, p.all ?? {}), zero()), time: { n: parts.reduce((n, p) => n + p.time.n, 0), seconds: parts.reduce((n, p) => n + Number(p.time.seconds), 0) },
    object: group("object", "id").sort(most), supplier: group("supplier", "id").sort(most), factory: group("factory", "id").sort(most), month: group("month", "month").sort((a, b) => String(a.month ?? "").localeCompare(String(b.month ?? ""))) };
}

const span = (seconds) => (seconds < 3600 ? `${Math.max(1, Math.round(seconds / 60))} phút` : seconds < 172800 ? `${(seconds / 3600).toLocaleString("vi-VN", { maximumFractionDigits: 1 })} giờ` : `${(seconds / 86400).toLocaleString("vi-VN", { maximumFractionDigits: 1 })} ngày`);
const lastDay = (month) => { const [y, m] = month.split("-").map(Number); return `${month}-${new Date(Date.UTC(y, m, 0)).getUTCDate()}`; };
const monthName = (month) => (month ? month.split("-").reverse().join("/") : "Chưa ghi ngày");

export async function dashboardPage(main, query) {
  const filter = Object.fromEntries(FILTERS.filter((k) => query.get(k)).map((k) => [k, query.get(k)]));
  const [c, answers] = await Promise.all([loadChoices(), Promise.allSettled(DATABASES.map((db) => call(db, "qaf_dashboard", { p: filter })))]);
  const refused = answers.find((a) => a.reason?.code === "REFUSED");
  if (refused) throw refused.reason; // điều kiện lọc sai: không hiện số của một bên
  const good = answers.filter((a) => a.value).map((a) => a.value);
  if (!good.length) throw answers[0].reason;
  const v = merge(good);
  const to = (more) => `#/records?${new URLSearchParams({ ...filter, ...more })}`;
  const link = (n, more, cls = "") => (n ? h("a", { href: to(more), class: cls }, num(n)) : h("span", { class: "help" }, "0"));

  const pick = (name, options) => select(known(options, query.get(name)), query.get(name) ?? "", { name });
  const of = (type) => [["", "Tất cả"], ...c.items.filter((i) => type.includes(i.type)).map((i) => [i.id, i.type === "FAC" ? i.name : `${i.code} — ${i.name}`])];
  const go = (values) => { location.hash = `#/dashboard?${new URLSearchParams(values)}`; };
  const form = h("form", { class: "filter", onsubmit: (event) => {
    event.preventDefault();
    const values = [...new FormData(event.target)].filter(([, x]) => x !== "").map(([k, x]) => [k, k === "from" || k === "to" ? isoOf(x) : x]);
    if (values.some(([, x]) => x === "")) { say("Ngày không hợp lệ, hãy nhập dd/mm/yyyy (ví dụ 28/12/2026).", true); return; }
    go(values);
  } }, field("Từ ngày", dateBox(query.get("from"), { name: "from" })), field("đến ngày", dateBox(query.get("to"), { name: "to" })), field("Tính theo", pick("by", [["", "Ngày nhận"], ["inspection", "Ngày kiểm tra"]])), field("Nhà máy", pick("factory", of(["FAC"]))),
    field("Đối tượng", pick("object", of(["MAT", "PKG"]))), field("Nhà cung cấp", pick("supplier", of(["ORG"]))), field("Biểu mẫu", pick("form", [["", "Tất cả"], ...c.all_forms.map((f) => [f, f])])),
    h("p", { class: "buttons" }, h("button", {}, "Xem"), h("a", { href: "#/dashboard", class: "btn plain" }, "Bỏ lọc")));

  const s = (k) => v.status[k] ?? 0;
  const running = ["DRAFT", "RETURNED", "REOPENED", "SUBMITTED", "CHECKED"].reduce((n, k) => n + s(k), 0);
  const twice = running + s("APPROVED") - v.all.n; // phiếu đã phê duyệt đang có thêm bản mở lại
  const tile = (label, value, note) => h("div", { class: "tile" }, h("span", {}, label), h("strong", {}, value), h("small", {}, note));

  const tip = h("div", { class: "tip", hidden: true });
  const swatch = (k) => h("i", { class: `c-${k}`, "aria-hidden": "true" });
  const legend = h("p", { class: "legend" }, RESULTS.map((k) => h("span", {}, swatch(k), CONCLUSION[k])));
  const words = (row) => [...RESULTS.filter((k) => row[k]).map((k) => `${CONCLUSION[k]}: ${num(row[k])} (${percent(row[k], row.done)})`), row.NONE ? `Phiếu cũ thiếu kết luận: ${num(row.NONE)}` : "", row.n - row.done > 0 ? `Chưa phê duyệt: ${num(row.n - row.done)}` : ""].filter(Boolean);
  // Thanh chia phần: chiều dài theo số phiếu đã phê duyệt so với dòng lớn nhất.
  const bar = (row, most, name) => {
    const parts = RESULTS.filter((k) => row[k]);
    const show = (x, y) => { fill(tip, h("b", {}, name), words(row).map((w) => h("span", {}, w))); tip.hidden = false; tip.style.left = `${Math.max(8, Math.min(x + 12, innerWidth - tip.offsetWidth - 8))}px`; tip.style.top = `${y + 16 + tip.offsetHeight > innerHeight ? y - tip.offsetHeight - 10 : y + 16}px`; };
    const hide = () => { tip.hidden = true; };
    const node = h("div", { class: "bar4", tabindex: "0", role: "img", "aria-label": `${name}. ${words(row).join(". ")}`, onpointermove: (e) => show(e.clientX, e.clientY), onpointerleave: hide, onfocus: (e) => { const b = e.target.getBoundingClientRect(); show(b.left, b.bottom - 12); }, onblur: hide },
      parts.map((k) => { const x = h("i", { class: `c-${k}` }); x.style.flexGrow = row[k]; return x; }));
    node.style.width = `${most ? Math.max(2, ((row.done - row.NONE) * 100) / most) : 0}%`;
    return h("div", { class: "barbox" }, row.done - row.NONE ? node : null);
  };
  const breakdown = (title, rows, first, more, none) => {
    const most = Math.max(0, ...rows.map((r) => r.done - r.NONE));
    const line = (r) => {
      const name = first(r), own = more(r);
      return h("tr", {}, h("td", {}, name), h("td", { class: "wide" }, bar(r, most, name)), h("td", { class: "num" }, num(r.n)), h("td", { class: "num" }, own ? link(r.done, { ...own, status: "APPROVED" }) : num(r.done)), RESULTS.map((k) => h("td", { class: "num" }, own ? link(r[k], { ...own, status: "APPROVED", conclusion: k }) : num(r[k]))), h("td", { class: "num" }, percent(r.ACCEPT, r.done)));
    };
    const head = [["", ""], ["Kết quả của phiếu đã phê duyệt", ""], ["Số phiếu", "num"], ["Đã phê duyệt", "num"], ...RESULTS.map((k) => [CONCLUSION[k], "num"]), ["Tỷ lệ đạt", "num"]];
    const body = h("tbody", {}, rows.slice(0, MOST).map(line));
    const rest = rows.length > MOST ? h("button", { type: "button", class: "plain small", onclick: () => { body.append(...rows.slice(MOST).map(line)); rest.remove(); } }, `Xem đủ ${rows.length} dòng`) : null;
    return h("section", { class: "card" }, h("h2", {}, title), rows.length ? [legend.cloneNode(true), h("div", { class: "scroll" }, h("table", { class: "dash" }, h("thead", {}, h("tr", {}, head.map(([t, cls]) => h("th", { class: cls }, t)))), body)), rest] : h("p", { class: "help" }, none));
  };
  const master = (r) => (r.code ? `${r.code} — ${r.name}` : "Chưa ghi");
  // Danh sách phiếu lọc được theo ngày: tháng nằm trong khoảng đang xem thì cắt theo khoảng đó.
  const months = (r) => (r.month ? { from: [filter.from ?? "", `${r.month}-01`].sort().at(-1), to: [filter.to || "9999-12-31", lastDay(r.month)].sort()[0] } : null);
  const objects = (type) => v.object.filter((r) => r.type === type);

  fill(main, h("h1", {}, "Dashboard"), h("details", { open: Object.keys(filter).length > 0 }, h("summary", {}, "Chọn khoảng ngày và lọc"), form),
    partial(answers.flatMap((a, i) => (a.value ? [] : [DATABASES[i].name]))),
    h("div", { class: "tiles" }, tile("Tổng số phiếu", num(v.all.n), `Không kể ${num(s("CANCELLED"))} phiếu đã hủy`), tile("Đang xử lý", num(running), twice > 0 ? `Gồm ${num(twice)} bản mở lại của phiếu đã phê duyệt` : "Chưa phê duyệt xong"),
      tile("Đã phê duyệt", link(s("APPROVED"), { status: "APPROVED" }), percent(s("APPROVED"), v.all.n) + " tổng số phiếu"), tile("Tỷ lệ đạt", percent(v.all.ACCEPT, v.all.done), `${num(v.all.ACCEPT)} trên ${num(v.all.done)} phiếu đã phê duyệt`),
      tile("Không đạt", link(v.all.REJECT, { status: "APPROVED", conclusion: "REJECT" }), percent(v.all.REJECT, v.all.done) + " phiếu đã phê duyệt"), tile("Từ lập đến phê duyệt", v.time.n ? span(v.time.seconds / v.time.n) : "—", v.time.n ? `Trung bình của ${num(v.time.n)} phiếu` : "Chưa có phiếu phê duyệt")),
    h("section", { class: "card" }, h("h2", {}, "Trạng thái"), h("ul", { class: "states" }, Object.entries(STATUS).filter(([k]) => k !== "SUPERSEDED").map(([k, label]) => h("li", {}, h("span", { class: `st st-${k}` }, label), " ", link(s(k), { status: k }))))),
    breakdown("Theo tháng, mới nhất trước", [...v.month].reverse(), (r) => monthName(r.month), months, "Không có phiếu trong phạm vi đang xem."),
    breakdown("Theo nguyên liệu", objects("MAT"), master, (r) => ({ object: r.id }), "Không có phiếu nguyên liệu."), breakdown("Theo bao bì", objects("PKG"), master, (r) => ({ object: r.id }), "Không có phiếu bao bì."),
    breakdown("Theo nhà cung cấp", v.supplier, master, (r) => (r.id ? { supplier: r.id } : null), "Không có phiếu."), breakdown("Theo nhà máy", v.factory, master, (r) => ({ factory: r.id }), "Không có phiếu."),
    h("p", { class: "help" }, `Tỷ lệ tính trên phiếu đã phê duyệt của cả hai Database cộng lại. Bấm vào số để xem đúng các phiếu đó.${filter.from || filter.to ? ` Đang xem từ ${day(filter.from ?? "") || "đầu"} đến ${day(filter.to ?? "") || "nay"}.` : ""}`), tip);
}

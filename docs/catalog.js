// Danh mục dùng chung và liên kết nhà cung cấp, nhà sản xuất. Luôn đọc và ghi ở DB01; DB02 nhận bản sao.
import { call, DB01, nudge } from "./router.js";
import { forgetChoices } from "./lists.js";
import { goneNote, removeBox } from "./trash.js";
import { ask, badge, button, choice, dateBox, dateValue, day, field, fill, h, lines, say, select, table, time } from "./ui.js";

const STATUSES = [["ACTIVE", "Đang dùng"], ["DRAFT", "Nháp"], ["INACTIVE", "Tạm ngưng"], ["RETIRED", "Ngừng hẳn"]];
const SIDES = [["SUPPLIER", "Nhà cung cấp"], ["MANUFACTURER", "Nhà sản xuất"]];
const PAGE = 50;
const today = () => new Date(Date.now() + 7 * 3600 * 1000).toISOString().slice(0, 10); // ngày Việt Nam
export const url = (path, values = {}) => {
  const q = new URLSearchParams(Object.entries(values).filter(([, v]) => v !== "" && v !== null && v !== undefined));
  return `#/${path}${q.size ? `?${q}` : ""}`;
};
const to = (code, text) => h("a", { href: `#/master/${code}` }, text ?? code);
const may = (me, perm) => me.perms.includes(`masterdata.${perm}`);

// Lưu ở DB01 xong thì chuyển ngay sang DB02 và nói rõ kết quả.
export async function saved(text, warning) {
  forgetChoices();
  const both = await nudge();
  say([text, both ? "Có hiệu lực trên cả hai Database." : "DB02 chưa nhận được, sẽ tự lấy trong vài phút.", warning].filter(Boolean).join(" "), !both || Boolean(warning));
}

// ------------------------------------------------------------------ rời trang khi đang nhập dở
let typing = null;
export const guard = (dirty) => (typing = dirty); // hàm trả lời “còn phần chưa lưu không”
let sending = null;
export const during = (work) => (sending = work); // rời trang đúng lúc đang lưu thì chờ lưu xong rồi mới hỏi
export const leaveCatalog = async () => {
  await sending?.catch(() => null);
  if (!typing?.()) return true;
  const answer = await ask({ title: "Có phần chưa lưu", messages: ["Rời trang bây giờ sẽ mất phần vừa nhập."], choices: [["go", "Rời trang, bỏ phần vừa nhập"]], closeText: "Ở lại" });
  if (answer) typing = null;
  return Boolean(answer);
};
addEventListener("beforeunload", (event) => { if (typing?.()) event.preventDefault(); });

// ------------------------------------------------------------------ danh sách
const tabs = (types, now, me) => h("nav", { class: "tabs" }, types.map((t) => h("a", { href: url("master", { type: t.type }), class: t.type === now ? "tab on" : "tab" }, t.name)),
  may(me, "view_masterrelation") ? h("a", { href: "#/links", class: now ? "tab" : "tab on" }, "Liên kết NCC/NSX") : null);
export const pager = (v, path, values) => {
  const last = Math.max(1, Math.ceil(v.total / v.limit));
  const go = (n, text) => h("a", { href: url(path, { ...values, page: n > 1 ? n : "" }), class: "btn plain small" }, text);
  return h("p", { class: "buttons" }, v.page > 1 ? go(v.page - 1, "‹ Trước") : null, last > 1 ? h("span", { class: "count" }, `Trang ${v.page}/${last}`) : null, v.page < last ? go(v.page + 1, "Sau ›") : null);
};
export const filterForm = (path, fixed, ...children) => h("form", { class: "filter", onsubmit: (event) => {
  event.preventDefault();
  location.hash = url(path, { ...fixed, ...Object.fromEntries(new FormData(event.target)) });
} }, children, h("p", { class: "buttons" }, h("button", {}, "Tìm"), h("a", { href: url(path, fixed), class: "btn plain" }, "Bỏ lọc")));

export async function masterList(main, query, me) {
  const p = Object.fromEntries(query);
  const v = await call(DB01, "qaf_master_list", { p: { ...p, limit: PAGE } });
  const pick = (name, options) => select([["", "Tất cả"], ...options], p[name] ?? "", { name });
  fill(main, h("header", { class: "head" }, h("h1", {}, "Danh mục dùng chung"), may(me, "add_masteritem") ? h("a", { href: url(`master/new/${v.type}`, { group: p.group === "none" ? "" : p.group }), class: "btn" }, `Thêm ${v.name.toLowerCase()}`) : null),
    tabs(v.types, v.type, me),
    filterForm("master", { type: v.type }, field("Tìm", h("input", { name: "q", value: p.q ?? "", placeholder: "Mã, tên, viết tắt, mã ngoài" })),
      v.group_name ? field(v.group_name, pick("group", [...v.groups, ...(v.ungrouped ? [["none", "Chưa có nhóm"]] : [])])) : null, field("Trạng thái", pick("status", STATUSES)),
      v.fields.length ? [field("Trường mở rộng", select([["", "—"], ...v.fields], p.fk ?? "", { name: "fk" })), field("có giá trị chứa", h("input", { name: "fv", value: p.fv ?? "" }))] : null,
      v.structured ? field("Cấu trúc", pick("need", [["1", "Chưa theo cấu trúc mới nhất"]])) : null),
    h("p", { class: "count" }, `${v.total} mục`),
    v.rows.length ? table(["Mã", "Tên", ...(v.group_name ? ["Nhóm"] : []), "Viết tắt", "Mã ngoài", "Thuộc tính", "Trạng thái", ""], v.rows.map((r) => h("tr", { class: r.status === "RETIRED" ? "old" : "" }, h("td", { class: "code" }, r.code), h("td", {}, to(r.code, r.name)), v.group_name ? h("td", {}, r.group ?? "—") : null,
      h("td", {}, r.short ?? "—"), h("td", {}, r.external ?? "—"), h("td", {}, r.attrs ?? "—"), h("td", {}, badge(r.status, r.status_name), r.behind ? h("small", {}, `Chưa theo cấu trúc ${r.behind}`) : null), h("td", {}, may(me, "change_masteritem") ? h("a", { href: `#/master/${r.code}/edit`, class: "btn plain small" }, "Sửa") : null))))
      : h("p", { class: "empty" }, "Không có mục nào."), pager(v, "master", p));
}

// ------------------------------------------------------------------ liên kết
const linkRows = (links, me, again) => links.length ? table(["Vai trò", "Đơn vị", "Từ ngày", "Đến ngày", "Tình trạng", "Ghi chú", ""], links.map((r) => {
  const end = dateBox(today(), { "aria-label": "Ngày kết thúc" });
  return h("tr", { class: r.open ? "" : "old" }, h("td", {}, r.role), h("td", {}, to(r.org, `${r.org} — ${r.org_name}`)), h("td", {}, day(r.from)), h("td", {}, day(r.to) || "—"), h("td", {}, r.state), h("td", {}, r.note ?? "—"),
    h("td", {}, r.open && may(me, "change_masterrelation") ? h("details", {}, h("summary", {}, "Kết thúc…"), h("div", { class: "buttons" }, end, button("Kết thúc liên kết", async () => {
      await call(DB01, "qaf_link_end", { p_id: r.id, p_day: dateValue(end.querySelector(".qdate")) });
      await saved("Đã đặt ngày kết thúc, lịch sử giữ nguyên.");
      await again();
    }, { class: "small" }))) : null));
})) : h("p", { class: "help" }, "Chưa có liên kết.");

function linkForm(items, orgs, again) {
  const item = items.length > 1 ? select([["", "— Chọn —"], ...items.map(([c, n]) => [c, `${c} — ${n}`])], "") : select(items, items[0]?.[0]);
  const side = select(SIDES, "SUPPLIER");
  const org = select([], "");
  const from = dateBox(today());
  const note = h("input", { maxlength: "300" });
  const offer = () => org.replaceChildren(h("option", { value: "" }, orgs[side.value].length ? "— Chọn —" : `Chưa có đơn vị nào mang vai trò ${SIDES.find(([k]) => k === side.value)[1].toLowerCase()}`), ...orgs[side.value].map(([c, n]) => h("option", { value: c }, `${c} — ${n}`)));
  side.addEventListener("change", offer);
  offer();
  return h("div", { class: "filter" }, items.length > 1 ? field("Bao bì hoặc nguyên liệu *", item) : null, field("Vai trò *", side), field("Đơn vị *", org), field("Từ ngày *", from), field("Ghi chú", note),
    h("p", { class: "buttons" }, button("Thêm liên kết", async () => {
      const day_ = dateValue(from.querySelector(".qdate"));
      if (!item.value || !org.value || !day_) throw new Error("Hãy chọn đủ đối tượng, đơn vị và ngày.");
      const r = await call(DB01, "qaf_link_add", { p: { item: item.value, org: org.value, side: side.value, from: day_, note: note.value } });
      await saved(`Đã liên kết ${r.item_name} với ${r.org_name} (${r.role}).`);
      await again();
    })));
}

export async function linksPage(main, query, me) {
  const p = Object.fromEntries(query);
  const again = () => linksPage(main, query, me);
  const [v, types] = await Promise.all([call(DB01, "qaf_links", { p: { ...p, limit: 20 } }), call(DB01, "qaf_master_list", { p: { limit: 1 } })]);
  fill(main, h("h1", {}, "Liên kết nhà cung cấp, nhà sản xuất"), tabs(types.types, "", me), h("p", { class: "help" }, "Không xóa liên kết: đặt ngày kết thúc để giữ lịch sử."),
    filterForm("links", {}, field("Tìm", h("input", { name: "q", value: p.q ?? "", placeholder: "Tên, mã đối tượng hoặc đơn vị" })), field("Loại", select([["", "Tất cả"], ["PKG", "Bao bì"], ["MAT", "Nguyên liệu"]], p.kind ?? "", { name: "kind" }))),
    may(me, "add_masterrelation") && v.items.length ? h("details", { class: "card" }, h("summary", {}, "Thêm liên kết"), linkForm(v.items, v.orgs, again)) : null,
    h("p", { class: "count" }, `${v.total} đối tượng`),
    v.rows.map((r) => h("section", { class: "card" }, h("h2", {}, to(r.code, `${r.code} — ${r.name}`), r.status !== "ACTIVE" ? [" ", badge(r.status, r.status_name)] : null), linkRows(r.links, me, again))), pager(v, "links", p));
}

// ------------------------------------------------------------------ một danh mục
export async function masterPage(main, code, me) {
  const m = await call(DB01, "qaf_master_item", { p_code: code });
  const again = () => masterPage(main, code, me);
  const row = (label, value) => [h("dt", {}, label), h("dd", {}, value || "—")];
  const canEdit = may(me, "change_masteritem");
  fill(main, h("p", {}, h("a", { href: url("master", { type: m.type }) }, `‹ ${m.type_name}`)), goneNote("master", m.code, m, again),
    h("section", { class: "card" }, h("header", { class: "head" }, h("h1", {}, m.name, " ", badge(m.status, m.status_name)), canEdit ? h("a", { href: `#/master/${m.code}/edit`, class: "btn" }, "Sửa") : null),
      h("p", {}, h("b", {}, m.code), ` · ${m.type_name}`, m.group ? [" · Nhóm ", to(m.group[0], m.group[1])] : null),
      m.newer ? h("div", { class: "note" }, h("p", {}, `Cấu trúc hiện hành là ${m.newer.name}; mục này đang theo ${m.structure ?? "cấu trúc chỉ có trường hệ thống"}.`), m.newer.missing.length ? h("p", {}, `Cần bổ sung: ${m.newer.missing.join(", ")}.`) : null, m.newer.invalid.length ? h("p", {}, `Giá trị không còn phù hợp: ${m.newer.invalid.join(", ")}.`) : null,
        canEdit ? h("a", { href: `#/master/${m.code}/edit?apply=1`, class: "btn plain small" }, "Áp dụng cấu trúc mới") : null) : null,
      h("dl", {}, row("Tên viết tắt", m.short), row("Mã tham chiếu ngoài", m.external), m.attrs.map(([l, x]) => row(l, x)), row("Hiệu lực", m.from || m.to ? `${day(m.from) || "—"} – ${day(m.to) || "—"}` : ""), row("Ghi chú", m.note), m.fields.map((f) => row(f.retired ? `${f.label} (ngừng dùng)` : f.label, f.text)),
        m.structure ? row("Cấu trúc áp dụng", m.structure) : null, row("Tạo", `${m.created[0]} ${time(m.created[1])}`), row("Cập nhật", `${m.updated[0]} ${time(m.updated[1])}`)),
      m.left.length ? h("div", { class: "note" }, h("b", {}, "Dữ liệu cũ ngoài cấu trúc, được giữ lại"), m.left.map((x) => h("p", {}, `${x.label}: ${x.text}`))) : null),
    m.links ? h("section", { class: "card" }, h("h2", {}, "Nhà cung cấp, nhà sản xuất"), linkRows(m.links, me, again), m.status === "ACTIVE" && may(me, "add_masterrelation") ? h("details", {}, h("summary", {}, "Thêm liên kết"), linkForm([[m.code, m.name]], m.orgs, again)) : null) : null,
    m.linked_to ? h("section", { class: "card" }, h("h2", {}, "Đang được liên kết với"), m.linked_to.length ? table(["Đối tượng", "Vai trò", "Từ ngày", "Đến ngày", "Tình trạng"], m.linked_to.map((r) => h("tr", { class: r.open ? "" : "old" }, h("td", {}, to(r.item, `${r.item} — ${r.item_name}`)), h("td", {}, r.role), h("td", {}, day(r.from)), h("td", {}, day(r.to) || "—"), h("td", {}, r.state)))) : h("p", { class: "help" }, "Chưa có liên kết.")) : null,
    m.member_types ? h("section", { class: "card" }, h("h2", {}, `Mục trong nhóm (${m.members.n})`), m.members.rows.map(([c, n]) => h("p", {}, to(c, `${c} — ${n}`))), m.member_types.map(([t, n]) => h("a", { href: url("master", { type: t, group: m.code }), class: "btn plain small" }, `Xem danh sách ${n.toLowerCase()}`))) : null,
    h("section", { class: "card" }, h("h2", {}, "Lịch sử"), m.history.length ? table(["Thời gian", "Người", "Việc", "Thay đổi"], m.history.map((x) => h("tr", {}, h("td", { class: "code" }, time(x.at)), h("td", {}, x.user), h("td", {}, x.what), h("td", {}, x.changes.map(([l, a, b]) => h("small", {}, h("b", {}, l), x.new ? `: ${b || "—"}` : `: ${a || "—"} → ${b || "—"}`)))))) : h("p", { class: "help" }, "Chưa có.")), removeBox("master", m.code, m, url("master", { type: m.type })));
}

// ------------------------------------------------------------------ thêm, sửa
// key: {type} khi thêm, {code} khi sửa. Cấu trúc trường do Database quyết định; đổi nhóm thì hỏi lại và giữ những gì đã gõ.
export async function masterForm(main, key, query) {
  let form;
  let boxes;
  let first = "";
  const read = () => Object.fromEntries(Object.entries(boxes).map(([k, el]) => [k, el.type === "checkbox" ? el.checked : el.classList.contains("qdate") ? dateValue(el) : el.value]));
  const ask_ = (more) => call(DB01, "qaf_master_form", { p: { ...key, ...more } });

  const draw = (v, typed = {}, note = "") => {
    form = v;
    boxes = {};
    const errors = {};
    const add = (name, label, el, hint) => {
      const box = el.classList.contains("dt") ? el.querySelector(".qdate") : el;
      if (name in typed && box.type !== "checkbox") box.value = box.classList.contains("qdate") ? day(typed[name]) || typed[name] : typed[name];
      boxes[name] = box;
      const wrap = field(label, el, hint);
      wrap.append((errors[name] = h("small", { class: "bad", role: "alert" })));
      return wrap;
    };
    const text = (value, max, props = {}) => h("input", { value: value ?? "", maxlength: String(max), autocomplete: "off", ...props });
    const extra = (f) => {
      const label = `${f.label}${f.unit ? ` (${f.unit})` : ""}${f.required && !f.locked ? " *" : ""}`;
      if (f.locked) return h("div", { class: "field auto" }, h("span", {}, label), h("b", {}, f.text || "—"), f.hint ? h("small", {}, f.hint) : null);
      const value = f.value === null ? "" : String(f.value);
      const el = f.options && f.widget === "buttons" ? choice(f.options, value, { "aria-label": f.label }) : f.options ? select([["", "— Chọn —"], ...f.options], value) : f.type === "date" ? dateBox(value) : f.type === "time" ? h("input", { type: "time", value }) : f.widget === "textarea" || f.type === "longtext" ? h("textarea", { rows: "2" }, value)
        : h("input", { value, autocomplete: "off", ...(["int", "decimal"].includes(f.type) ? { inputmode: "decimal" } : {}) });
      return add(`x_${f.key}`, label, el, f.hint);
    };
    const group = v.groups ? select([["", "— Chọn nhóm —"], ...v.groups], v.group ?? "") : null;
    const again = async (more = {}) => { const t = read(); draw(await ask_({ group: group?.value, apply: form.apply, ...more }), t, "Đã nạp các trường theo lựa chọn mới. Chưa lưu: hãy kiểm tra rồi bấm Lưu."); };
    const fields = v.fields.map(extra);
    const known = new Set(v.fields.map((f) => `x_${f.key}`));
    const dropped = Object.entries(typed).filter(([k, x]) => k.startsWith("x_") && !known.has(k) && x !== "" && x !== (first[k] ?? "")).map(([, x]) => x);
    const main_ = h("div", { class: "fields" },
      group ? add("group", `${v.group_name}${v.group_required ? " *" : ""}`, group, v.group_missing ? "Mục cũ chưa có nhóm: vẫn dùng được. Khi biết đúng nhóm, hãy chọn để bổ sung; hệ thống không tự gán." : null) : null,
      add("name", "Tên *", text(v.name, 300)), add("short_name", "Tên viết tắt", text(v.short_name, 100)), add("external_code", "Mã tham chiếu ngoài", text(v.external_code, 100)), add("status", "Trạng thái *", select(STATUSES, v.status)),
      v.attrs.map((a) => add(`attr_${a.key}`, a.label, a.options ? select([["", "—"], ...a.options], a.value ?? "") : text(a.value, 200))),
      add("valid_from", "Hiệu lực từ", dateBox(v.valid_from)), add("valid_to", "Hiệu lực đến", dateBox(v.valid_to)), add("note", "Ghi chú", h("textarea", { rows: "2" }, v.note ?? "")));
    const keep = h("input", { type: "checkbox" });
    if (v.left.length && v.ask_keep) boxes.keep = keep;
    const error = h("p", { class: "bad", role: "alert" });
    group?.addEventListener("change", () => again().catch((e) => { error.textContent = lines(e).join(" "); }));

    const save = async () => {
      Object.values(errors).forEach((el) => (el.textContent = ""));
      error.textContent = "";
      keepError.textContent = "";
      const t = read();
      const part = (prefix) => Object.fromEntries(Object.entries(t).filter(([k]) => k.startsWith(prefix)).map(([k, x]) => [k.slice(prefix.length), x]));
      const plain = Object.fromEntries(["name", "short_name", "external_code", "status", "valid_from", "valid_to", "note", ...(group ? ["group"] : [])].map((k) => [k, t[k]]));
      let r;
      try {
        r = await during(call(DB01, "qaf_master_save", { p: { ...key, ...plain, row_version: form.row_version, attrs: part("attr_"), values: part("x_"), schema: form.schema, apply: form.apply, keep: Boolean(t.keep) } }));
      } catch (e) {
        if (e.code === "REDRAW") return again();
        if (e.code === "FIELDS" && e.details) {
          for (const [k, x] of Object.entries(e.details)) if (errors[k]) errors[k].textContent = x;
          keepError.textContent = e.details.keep ?? "";
          boxes[Object.keys(boxes).find((k) => e.details[k])]?.focus();
        }
        error.textContent = lines(e).join(" ");
        return undefined;
      }
      typing = null;
      await saved(`Đã lưu ${r.code} — ${r.name}.`);
      if (main.isConnected) location.hash = `#/master/${r.code}`;
      return undefined;
    };
    const keepError = h("small", { class: "bad", role: "alert" });
    fill(main, h("h1", {}, v.code ? `Sửa ${v.code}` : `Thêm ${v.type_name.toLowerCase()}`),
      v.code ? null : h("p", { class: "help" }, `Mã ${v.type}-… do hệ thống tự cấp khi lưu, không đổi và không dùng lại.`), note ? h("p", { class: "msg" }, note) : null,
      v.newer ? h("div", { class: "note" }, h("p", {}, `Có cấu trúc mới ${v.newer.name}. Mục này đang theo ${v.structure ?? "cấu trúc chỉ có trường hệ thống"} và giữ nguyên dữ liệu.`), v.newer.missing.length ? h("p", {}, `Cần bổ sung khi áp dụng: ${v.newer.missing.join(", ")}.`) : null, v.newer.invalid.length ? h("p", {}, `Giá trị không còn phù hợp: ${v.newer.invalid.join(", ")}.`) : null,
        button("Áp dụng cấu trúc mới", () => again({ apply: true }), { class: "plain small" })) : null,
      dropped.length ? h("p", { class: "note" }, `Phần vừa nhập không có trong cấu trúc này nên sẽ không được lưu: ${dropped.join("; ")}.`) : null,
      h("p", { class: "legend" }, h("span", { class: "key need" }, "Vàng nhạt, có *"), " bắt buộc nhập · ", h("span", { class: "key" }, "Trắng"), " không bắt buộc"),
      h("section", { class: "card" }, h("h2", {}, "Thông tin chung"), main_), fields.length ? h("section", { class: "card" }, h("h2", {}, `Thông tin theo cấu trúc ${v.structure}`), h("div", { class: "fields" }, fields)) : null,
      v.left.length ? h("div", { class: "note" }, h("b", {}, "Dữ liệu cũ ngoài cấu trúc (được giữ lại, không xóa)"), v.left.map((x) => h("p", {}, `${x.label}: ${x.text}`)), v.ask_keep ? [h("label", { class: "check" }, keep, "Tôi đã xem và đồng ý giữ lại các giá trị này làm dữ liệu cũ."), keepError] : null) : null,
      h("div", { class: "bar" }, button("Lưu", save), h("a", { href: v.code ? `#/master/${v.code}` : url("master", { type: v.type }), class: "btn plain" }, "Hủy"), error));
    if (!first) first = read();
    typing = () => main.isConnected && JSON.stringify({ ...first, ...read() }) !== JSON.stringify({ ...read(), ...first });
  };
  draw(await ask_({ apply: query.get("apply") === "1", ...(query.get("group") ? { group: query.get("group") } : {}) }));
}

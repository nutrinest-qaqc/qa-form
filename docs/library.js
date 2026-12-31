// Thư viện trường và cấu trúc danh mục. Luôn đọc và ghi ở DB01; DB02 nhận bản sao. Quy tắc và câu báo lỗi do Database quyết định.
import { call, DB01 } from "./router.js";
import { during, filterForm, guard, pager, saved } from "./catalog.js";
import { goneNote, removeBox } from "./trash.js";
import { act, area, legend, link, list, pickFrom, sheet, text, tick } from "./standards.js";
import { ask, badge, button, choice, dateBox, dateValue, field, fill, h, lines, select, table, time } from "./ui.js";

const yes = (v) => (v ? "Có" : "Không");
const dash = (v) => (v === null || v === undefined || v === "" ? "—" : v);
export const pairs = (rows) => h("dl", {}, rows.filter(([, v]) => v !== null && v !== undefined && v !== "").map(([k, v]) => [h("dt", {}, k), h("dd", {}, v)]));
export const who = (name, at) => (name ? `${name}, ${time(at)}` : null);

export const configTabs = (now, me) => h("nav", { class: "tabs" }, [["#/forms", "Biểu mẫu", "forms", "formcfg.view_form"], ["#/fields", "Thư viện trường", "fields", "fieldlib.view_fielddefinition"], ["#/structures", "Cấu trúc danh mục", "structures", "masterdata.view_masterschemaversion"]]
  .filter(([, , , perm]) => me.perms.includes(perm)).map(([href, t, k]) => h("a", { href, class: k === now ? "tab on" : "tab" }, t)));

export const changes = (rows) => h("details", { class: "card" }, h("summary", {}, h("b", {}, "Lịch sử thay đổi")), rows.length ? table(["Lúc", "Người", "Việc", "Nội dung"], rows.map((a) =>
  h("tr", {}, h("td", { class: "code" }, time(a.at)), h("td", {}, a.user), h("td", {}, a.action), h("td", {}, a.lines.map((x) => h("small", {}, x)))))) : h("p", { class: "help" }, "Chưa có."));

const versionLinks = (v, base) => v.versions.length > 1 ? h("p", { class: "buttons" }, "Phiên bản: ", v.versions.map((x) => x.no === v.v.no ? h("b", {}, `V${x.no}`) : h("a", { href: `${base}?v=${x.no}`, title: x.name }, `V${x.no}`))) : null;

// Gửi kiểm tra, xác nhận, phát hành, trả lại, phiên bản mới: trường và cấu trúc dùng chung.
function flow(v, name, run, edit, more = []) {
  const c = v.can;
  const go = (action, extra = {}) => run({ action, row_version: v.work?.row_version, ...extra });
  return [c.self ? h("p", { class: "note" }, "Bạn đã soạn hoặc sửa phiên bản này nên không được tự kiểm tra, phát hành. Cần người khác thực hiện.") : null,
    h("p", { class: "buttons" }, c.edit ? [link(edit, "Sửa bản nháp", "btn"), button("Gửi kiểm tra", () => go("submit"), { class: "plain" })] : null, c.check ? button("Xác nhận đã kiểm tra", () => go("check")) : null, c.release ? button("Phát hành", () => go("release")) : null,
      c.return ? button("Trả lại bản nháp", async () => { const a = await ask({ title: `Trả lại ${name}?`, text: "Lý do", required: true, choices: [["ok", "Trả lại"]] }); if (a) await go("return", { reason: a.text }); }, { class: "plain" }) : null, more)];
}

// ------------------------------------------------------------------ thư viện trường
export async function fieldList(main, query, me) {
  const p = Object.fromEntries(query);
  const v = await call(DB01, "qaf_fields", { p });
  const pick = (name, options) => select([["", "Tất cả"], ...options], p[name] ?? "", { name });
  fill(main, h("header", { class: "head" }, h("h1", {}, "Thư viện trường"), v.can_create ? link("#/fields/new", "Thêm trường", "btn") : null), configTabs("fields", me),
    h("p", { class: "help" }, "Mỗi trường khai báo một lần rồi dùng lại trong nhiều biểu mẫu và cấu trúc danh mục."),
    filterForm("fields", {}, field("Tìm", h("input", { name: "q", value: p.q ?? "", placeholder: "Mã, tên, mô tả" })), field("Kiểu dữ liệu", pick("type", v.names.type)), field("Loại trường", pick("cls", v.names.class)), field("Nhóm", pick("group", v.groups.map((g) => [g, g]))),
      field("Trạng thái", pick("status", v.names.field_status)), field("Đang chờ xử lý", pick("wait", v.names.status.slice(0, 3)))),
    h("p", { class: "count" }, `${v.total} trường`),
    v.rows.length ? table(["Tên trường", "Nhóm", "Kiểu dữ liệu", "Phiên bản", "Trạng thái"], v.rows.map((r) => h("tr", { class: r.status === "RETIRED" ? "old" : "" }, h("td", {}, h("a", { href: `#/fields/${r.key}` }, r.label), h("small", {}, `${r.key}${r.cls === "SYSTEM" ? " · trường hệ thống" : ""}`)), h("td", {}, dash(r.group)),
      h("td", {}, r.type, r.unit ? ` (${r.unit})` : null, r.master_type ? h("small", {}, r.master_type) : null), h("td", {}, `V${r.no}`), h("td", {}, badge(r.status, r.status_name), r.open ? h("small", {}, `V${r.open.no}: ${r.open.name}`) : null))))
      : h("p", { class: "empty" }, "Không có trường nào khớp."), pager({ ...v, limit: 20 }, "fields", p));
}

export async function fieldPage(main, key, query, me) {
  const p = { key, v: query.get("v") ?? "" };
  const v = await call(DB01, "qaf_field", { p });
  const x = v.v;
  const again = () => fieldPage(main, key, new URLSearchParams(), me);
  const run = async (more) => { const r = await act("qaf_field_action", { key, ...more }); await saved(r.text); await again(); };
  const answer = h("output", { class: "help" });
  const box = v.type === "date" ? dateBox("", { "aria-label": "Giá trị thử" }) : x.choices && x.widget === "buttons" ? choice(x.choices, "", { "aria-label": "Giá trị thử" }) : x.choices ? pickFrom("— Chọn —", x.choices, "") : text("", 500, { "aria-label": "Giá trị thử" });
  fill(main, goneNote("field", key, v, again), h("header", { class: "head" }, h("h1", {}, `${x.label} `, badge(v.status, v.status_name)), h("p", { class: "buttons" }, link("#/fields", "Thư viện trường"), v.can.new ? button("Tạo phiên bản mới", () => run({ action: "new" }), { class: "plain" }) : null)), configTabs("fields", me),
    v.retired ? h("p", { class: "note" }, `Ngừng dùng bởi ${v.retired.user}, ${time(v.retired.at)}: ${v.retired.reason}`) : null,
    h("section", { class: "card" }, h("h2", {}, `Phiên bản V${x.no} — ${x.status_name}`), versionLinks(v, `#/fields/${key}`), pairs([["Mã trường", key], ["Loại", v.cls_name], ["Kiểu dữ liệu", v.type_name], ["Nhóm", x.group_name], ["Mô tả", x.description], ["Cách hiển thị", x.widget_name], ["Đơn vị", x.uom_name ?? x.unit], ["Danh mục liên kết", x.master_name], ["Số chữ số thập phân", x.decimals], ["Giới hạn", x.rules],
      ["Lựa chọn", x.options?.length ? x.options.map((o) => `${o.code} — ${o.label}${o.active === false ? " (ngừng dùng)" : ""}`).join("; ") : null], ["Ghi chú thay đổi", x.change_note], ["Người soạn", x.author], ["Sửa gần nhất", who(x.editor, x.updated_at)], ["Kiểm tra", who(x.checker, x.checked_at)], ["Phát hành", who(x.releaser, x.released_at)]]),
      v.work && v.work.no !== x.no ? h("p", { class: "note" }, `Đang có V${v.work.no}: ${v.work.name}. `, h("a", { href: `#/fields/${key}?v=${v.work.no}` }, "Xem")) : null,
      flow(v, x.label, run, `#/fields/${key}/edit`, v.can.retire ? button("Ngừng dùng trường", async () => {
        const a = await ask({ title: `Ngừng dùng “${x.label}”?`, messages: ["Trường không chọn được cho biểu mẫu và cấu trúc mới. Phiếu và danh mục đã có giữ nguyên giá trị."], text: "Lý do", required: true, choices: [["ok", "Ngừng dùng"]] });
        if (a) await run({ action: "retire", reason: a.text });
      }, { class: "plain" }) : null)),
    v.system ? null : h("section", { class: "card" }, h("h2", {}, "Thử một giá trị"), h("p", { class: "help" }, "Kiểm tra trường nhận và hiện giá trị ra sao. Không lưu gì."), h("div", { class: "buttons" }, h("div", { class: "field" }, box), button("Thử", async () => {
      const el = box.classList.contains("dt") ? box.querySelector(".qdate") : box;
      const r = await act("qaf_field_try", { key, v: String(x.no), raw: el.classList.contains("qdate") ? dateValue(el) : el.value });
      answer.className = r.error ? "bad" : "good";
      answer.textContent = r.error ?? `Hợp lệ, hiện là: ${r.text || "(trống)"}`;
    }), answer)),
    h("section", { class: "card" }, h("h2", {}, "Đang dùng ở đâu"), v.used_in.length || v.used_forms.length ? h("ul", {}, v.used_in.map((s) => h("li", {}, `Cấu trúc danh mục: ${s.name}`)), v.used_forms.map((s) => h("li", {}, `Biểu mẫu: ${s.name}`))) : h("p", { class: "help" }, "Chưa dùng trong cấu trúc hay biểu mẫu nào.")), changes(v.history), removeBox("field", key, v, "#/fields"));
}

// Bảng lựa chọn của trường kiểu danh sách. Mã đã phát hành không bỏ được, chỉ ngừng dùng.
function optionBox(options) {
  const body = h("div");
  const row = (o = { code: "", label: "", active: true }) => {
    const line = h("div", { class: "optrow" }, h("span", { class: "need" }, text(o.code, 40, { placeholder: "Mã, ví dụ KHO_MAT", "aria-label": "Mã lựa chọn" })), h("span", { class: "need" }, text(o.label, 200, { placeholder: "Tên hiện ra", "aria-label": "Tên lựa chọn" })),
      h("label", { class: "check" }, tick(o.active !== false), "Đang dùng"), h("button", { type: "button", class: "plain small", "aria-label": "Bỏ lựa chọn", onclick: () => line.remove() }, "✕"));
    return line;
  };
  body.append(...(options?.length ? options : [{}, {}]).map((o) => row({ code: "", label: "", ...o })));
  const root = h("div", {}, body, h("button", { type: "button", class: "plain small", onclick: () => body.append(row()) }, "+ Thêm lựa chọn"));
  Object.defineProperty(root, "value", { get: () => [...body.children].map((l) => { const [code, label, active] = l.querySelectorAll("input"); return { code: code.value, label: label.value, active: active.checked }; }).filter((o) => o.code.trim() || o.label.trim()) });
  return root;
}

export async function fieldForm(main, key) {
  const v = await call(DB01, "qaf_field_form", { p: key ? { key } : {} });
  const groups = h("datalist", { id: "field-groups" }, v.groups.map((g) => h("option", { value: g })));
  const draw = (type, d) => {
    const number = ["int", "decimal"].includes(type);
    const limit = (value) => (type === "date" ? dateBox(value) : text(value, 20, { inputmode: "decimal" }));
    const kind = select(v.names.type.filter(([k]) => v.types.includes(k)), type);
    const boxes = [...(key ? [] : [["data_type", "Kiểu dữ liệu *", kind, "Đã phát hành thì không đổi kiểu được."], ["field_key", "Mã trường", text(d.field_key, 50, { placeholder: "để trống: hệ thống tự cấp" }), "Chữ thường không dấu, số và gạch dưới."]]),
      ["label", "Tên trường *", text(d.label, 200)], ["group_name", "Nhóm trường *", text(d.group_name, 100, { list: "field-groups" }), "Chọn nhóm có sẵn hoặc gõ nhóm mới."], ["widget", "Cách hiển thị *", select(v.names.widget.filter(([k]) => v.names.fits[type].includes(k)), d.widget ?? v.names.fits[type][0])],
      ...(number ? [["uom", "Đơn vị", pickFrom("— Không có —", v.uoms, d.uom)]] : []), ...(type === "decimal" ? [["decimals", "Số chữ số thập phân *", text(d.decimals ?? "2", 2, { inputmode: "numeric" })]] : []),
      ...(number || type === "date" ? [["min", "Giá trị nhỏ nhất", limit(d.min)], ["max", "Giá trị lớn nhất", limit(d.max)]] : []), ...(type === "text" ? [["min_length", "Số ký tự ít nhất", text(d.min_length, 4, { inputmode: "numeric" })], ["max_length", "Số ký tự nhiều nhất", text(d.max_length, 4, { inputmode: "numeric" })]] : []),
      ...(type === "master_ref" ? [["master_type", "Danh mục liên kết *", pickFrom("— Chọn —", v.masters, d.master_type)]] : []), ["description", "Mô tả", area(d.description, { maxlength: "2000" })], ["change_note", "Ghi chú thay đổi", text(d.change_note, 500)]];
    const s = sheet([...boxes, ...(type === "enum" ? [["options", "Danh sách lựa chọn *", optionBox(d.options)]] : [])]);
    // Danh sách lựa chọn có nhiều ô nên không bọc trong một nhãn.
    if (s.parts.options) { const w = s.parts.options; const div = h("div", { class: "field" }, h("span", {}, "Danh sách lựa chọn *"), w.el, w.error); w.wrap.replaceWith(div); w.wrap = div; }
    if (!key) kind.onchange = () => draw(kind.value, { ...s.read(), widget: undefined, options: undefined, min: "", max: "" });
    fill(main, h("h1", {}, key ? `Sửa trường “${d.label}” — bản nháp V${d.no}` : "Thêm trường"), legend(), groups, h("section", { class: "card" }, h("div", { class: "fields" }, Object.entries(s.parts).filter(([k]) => k !== "options").map(([, w]) => w.wrap)), s.parts.options?.wrap ?? null),
      h("div", { class: "bar" }, button("Lưu bản nháp", async () => {
        const r = await s.save((values) => act("qaf_field_save", key ? { key, row_version: d.row_version, values } : { values }));
        if (!r) return;
        await saved(r.text);
        if (main.isConnected) location.hash = `#/fields/${r.key ?? key}`;
      }), link(key ? `#/fields/${key}` : "#/fields", "Hủy", "btn plain"), s.error));
    s.watch(main);
  };
  draw(v.d?.data_type ?? "text", v.d ?? {});
}

// ------------------------------------------------------------------ cấu trúc danh mục
export async function structureList(main, query, me) {
  const p = Object.fromEntries(query);
  const v = await call(DB01, "qaf_structures", { p });
  fill(main, h("h1", {}, "Cấu trúc danh mục"), configTabs("structures", me), h("p", { class: "help" }, "Quy định thêm trường nào cho từng loại danh mục. Nhóm có cấu trúc riêng thì dùng cấu trúc riêng, còn lại dùng cấu trúc chung của loại."),
    filterForm("structures", {}, field("Tìm", h("input", { name: "q", value: p.q ?? "", placeholder: "Loại, nhóm, tên trường" }))),
    v.length ? v.map((t) => h("section", { class: "card" }, h("h2", {}, `${t.name} (${t.type})`), table(["Phạm vi", "Số mục", "Đang hiệu lực", "Đang soạn"], t.rows.map((r) => h("tr", { class: r.inactive ? "old" : "" }, h("td", {}, h("a", { href: `#/structures/${t.type}/${r.scope}` }, r.name), r.scope === "chung" ? null : h("small", {}, r.scope)), h("td", { class: "num" }, String(r.items)),
      h("td", {}, r.eff ? `V${r.eff.no}, ${r.eff.fields} trường` : r.scope === "chung" ? "Chưa có" : "Theo cấu trúc chung"), h("td", {}, r.work ? badge(r.work.status, `V${r.work.no}: ${r.work.name}`) : "—")))))) : h("p", { class: "empty" }, "Không có cấu trúc nào khớp."));
}

export async function structurePage(main, type, scope, query, me) {
  const v = await call(DB01, "qaf_structure", { p: { type, scope, v: query.get("v") ?? "" } });
  const base = `#/structures/${type}/${scope}`;
  const x = v.v;
  const title = `${v.type_name}${v.group_name ? ` — ${v.group_name}` : v.grouped ? " — cấu trúc chung" : ""}`;
  const run = async (more) => { const r = await act("qaf_structure_action", { type, scope, ...more }); await saved(r.text); if (more.action === "new" && r.no) location.hash = `${base}/edit`; else await structurePage(main, type, scope, new URLSearchParams(), me); };
  const boxes = x ? x.fields.filter((f) => !f.retired).map((f) => [f.key, `${f.label}${f.unit ? ` (${f.unit})` : ""}${f.required ? " *" : ""}`, f.options && f.widget === "buttons" ? choice(f.options, f.value, { "aria-label": f.label }) : f.options ? pickFrom("— Chọn —", f.options, f.value) : f.type === "date" ? dateBox(f.value) : text(f.value, 500)]) : [];
  const s = sheet(boxes);
  const result = h("p", { role: "status" });
  fill(main, h("header", { class: "head" }, h("h1", {}, title), h("p", { class: "buttons" }, link("#/structures", "Cấu trúc danh mục"), v.can.new ? [button("Tạo phiên bản mới", () => run({ action: "new" }), { class: "plain" }), v.copy ? button(`Tạo từ ${v.copy}`, () => run({ action: "new", copy: true }), { class: "plain" }) : null] : null)), configTabs("structures", me),
    h("p", { class: "help" }, `Trường có sẵn của hệ thống: ${v.system.join(", ")}.`),
    x ? h("section", { class: "card" }, h("h2", {}, `Phiên bản V${x.no} — ${x.status_name}`), versionLinks(v, base),
      x.fields.length ? table(["Tên hiển thị", "Kiểu dữ liệu", "Bắt buộc", "Cách hiển thị", "Mặc định"], x.fields.map((f) => h("tr", { class: f.retired ? "old" : "" }, h("td", {}, h("a", { href: `#/fields/${f.key}?v=${f.no}` }, f.label), h("small", {}, `${f.key} V${f.no}${f.retired ? " · đã ngừng dùng" : ""}`)), h("td", {}, f.type_name, f.unit ? ` (${f.unit})` : null), h("td", {}, yes(f.required)), h("td", {}, f.widget_name, f.locked ? h("small", {}, "Chỉ đọc") : null), h("td", {}, dash(f.default_text)))))
        : h("p", { class: "help" }, "Chưa có trường mở rộng nào."),
      x.impact ? h("p", { class: x.impact.missing || x.impact.invalid ? "note" : "help" }, `Tác động: ${x.impact.total} mục thuộc phạm vi này, ${x.impact.behind} mục chưa theo phiên bản này, ${x.impact.missing} mục thiếu giá trị bắt buộc, ${x.impact.invalid} mục có giá trị không còn hợp lệ. Giá trị đã lưu không bị đổi.`) : null,
      x.diff ? list(`Khác với V${x.diff.no} đang hiệu lực`, x.diff.lines.length ? x.diff.lines : ["Không có khác biệt."]) : null,
      pairs([["Ghi chú", x.note], ["Người soạn", who(x.author, x.at)], ["Sửa gần nhất", who(x.editor, x.updated_at)], ["Kiểm tra", who(x.checker, x.checked_at)], ["Phát hành", who(x.releaser, x.released_at)]]), flow(v, title, run, `${base}/edit`)) : h("p", { class: "empty" }, v.grouped && scope !== "chung" ? "Nhóm này chưa có cấu trúc riêng, đang dùng cấu trúc chung của loại." : "Chưa có cấu trúc nào."),
    boxes.length ? h("details", { class: "card" }, h("summary", {}, h("b", {}, "Nhập thử")), h("p", { class: "help" }, "Kiểm tra các ô như khi thêm mục danh mục. Không lưu gì."), h("div", { class: "fields" }, s.wraps), h("p", { class: "buttons" }, button("Kiểm tra", async () => {
      const wrong = await act("qaf_structure_try", { type, scope, v: String(x.no), values: s.read() });
      Object.entries(s.parts).forEach(([k, w]) => (w.error.textContent = wrong[k] ?? ""));
      const n = Object.keys(wrong).length;
      result.className = n ? "bad" : "good";
      result.textContent = n ? `Còn ${n} ô cần sửa.` : "Mọi ô hợp lệ.";
    }), result)) : null, changes(v.history));
}

// Nút đổi chỗ và bỏ một dòng: dùng cho cấu trúc và biểu mẫu.
export const mover = (items, i, redraw, label) => h("span", { class: "mover" },
  [[-1, "▲", "Chuyển lên"], [1, "▼", "Chuyển xuống"]].map(([d, sign, name]) => h("button", { type: "button", class: "plain small", disabled: !items[i + d], "aria-label": `${name}: ${label}`, title: name, onclick: () => { [items[i], items[i + d]] = [items[i + d], items[i]]; redraw(); } }, sign)),
  h("button", { type: "button", class: "plain small", "aria-label": `Bỏ: ${label}`, title: "Bỏ", onclick: () => { items.splice(i, 1); redraw(); } }, "✕"));

export async function structureForm(main, type, scope) {
  const v = await call(DB01, "qaf_structure_form", { p: { type, scope } });
  const base = `#/structures/${type}/${scope}`;
  const spare = new Map(v.spare.map((x) => [x.key, x]));
  const rows = v.rows.map((r) => ({ key: r.key, label: r.label ?? "", required: Boolean(r.required), readonly: Boolean(r.readonly), default: r.default ?? "", widget: r.widget ?? "" }));
  const note = text(v.note, 500);
  const body = h("div");
  const add = h("div");
  const problem = h("p", { class: "bad", role: "alert" });
  let wrong = {};
  const typed = () => JSON.stringify([rows, note.value]);
  let first = typed();
  const draw = () => {
    fill(body, rows.length ? rows.map((r, i) => {
      const f = spare.get(r.key);
      const set = (k) => (e) => (r[k] = e.target.type === "checkbox" ? e.target.checked : e.target.classList.contains("qdate") ? dateValue(e.target) : e.target.value);
      const standard = !f ? null : f.choices ? pickFrom("— Không có —", f.choices, r.default) : f.type === "date" ? dateBox(r.default, { oninput: set("default") }) : text(r.default, 500);
      if (standard && f.type !== "date") standard.oninput = set("default");
      return h("div", { class: "card row" }, h("div", { class: "head" }, h("b", {}, f?.label ?? r.key, f?.unit ? ` (${f.unit})` : null), mover(rows, i, draw, f?.label ?? r.key)), f ? h("small", {}, `${r.key} · ${v.names.type.find(([k]) => k === f.type)?.[1]} · ${f.group}`) : h("small", { class: "bad" }, "Trường không còn dùng được, hãy bỏ dòng này."),
        f ? h("div", { class: "fields" }, field("Tên hiển thị riêng", text(r.label, 200, { placeholder: f.label, oninput: set("label") })), field("Giá trị mặc định", standard), field("Cách hiển thị", select(v.names.widget.filter(([k]) => v.names.fits[f.type].includes(k)), r.widget || f.widget, { oninput: set("widget") })),
          h("div", {}, h("label", { class: "check" }, h("input", { type: "checkbox", checked: r.required, oninput: set("required") }), "Bắt buộc nhập"), h("label", { class: "check" }, h("input", { type: "checkbox", checked: r.readonly, oninput: set("readonly") }), "Chỉ đọc, luôn dùng giá trị mặc định"))) : null, h("small", { class: "bad" }, wrong[r.key] ?? ""));
    }) : h("p", { class: "empty" }, "Chưa chọn trường nào."));
    const left = v.spare.filter((x) => !rows.some((r) => r.key === x.key));
    const pick = pickFrom(left.length ? "— Chọn trường để thêm —" : "Đã dùng hết các trường", left.map((x) => [x.key, `${x.label}${x.unit ? ` (${x.unit})` : ""} · ${x.group}`]), "");
    pick.setAttribute("aria-label", "Trường trong thư viện");
    pick.onchange = () => { if (!pick.value) return; rows.push({ key: pick.value, label: "", required: false, readonly: false, default: "", widget: spare.get(pick.value).widget }); draw(); };
    fill(add, pick);
  };
  draw();
  fill(main, h("h1", {}, `Sửa cấu trúc ${v.type_name}${v.group_name ? ` — ${v.group_name}` : ""}, bản nháp V${v.no}`), h("p", { class: "help" }, "Thiếu trường cần dùng? Thêm ở Thư viện trường và phát hành trước."), body, h("section", { class: "card" }, h("h2", {}, "Thêm trường"), add), h("section", { class: "card" }, field("Ghi chú thay đổi", note)),
    h("div", { class: "bar" }, button("Lưu bản nháp", async () => {
      wrong = {};
      problem.textContent = "";
      try {
        const r = await during(act("qaf_structure_save", { type, scope, row_version: v.row_version, note: note.value, rows: rows.map((r) => ({ ...r, default: String(r.default) })) }));
        guard(null);
        await saved(r.text);
        if (main.isConnected) location.hash = base;
      } catch (e) {
        wrong = e.code === "FIELDS" && e.details && !Array.isArray(e.details) ? e.details : {};
        problem.textContent = lines(e).join(" ");
        draw();
      }
    }), link(base, "Hủy", "btn plain"), problem));
  guard(() => main.isConnected && typed() !== first);
}

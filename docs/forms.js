// Biểu mẫu: danh sách, một phiên bản, tạo mới, soạn cấu hình, nhập thử, xem bố cục. Luôn đọc và ghi ở DB01; DB02 nhận bản sao.
// Quy tắc và câu báo lỗi do Database quyết định; giới hạn, số mẫu, Ac/Re luôn lấy từ tiêu chuẩn, không khai báo ở đây.
import { call, DB01, DB02 } from "./router.js";
import { during, filterForm, guard, saved } from "./catalog.js";
import { goneNote, removeBox } from "./trash.js";
import { act, area, legend, link, list, nameOf, pickFrom, simpleForm, text } from "./standards.js";
import { changes, configTabs, pairs, who } from "./library.js";
import { recordPage } from "./record.js";
import { ask, badge, button, dateBox, dateValue, day, field, fill, h, lines, select, table } from "./ui.js";

const tone = { EFFECTIVE: "APPROVED", SUPERSEDED: "", RETIRED: "RETIRED", REVIEW: "REVIEW" };
const state = (status, name) => badge(tone[status] ?? status, name);

// ------------------------------------------------------------------ danh sách
export async function formList(main, query, me) {
  const p = Object.fromEntries(query);
  const v = await call(DB01, "qaf_forms", { p });
  const to = (id, t) => h("a", { href: `#/forms/${id}` }, t);
  fill(main, h("header", { class: "head" }, h("h1", {}, "Biểu mẫu"), v.can_create ? link("#/forms/new", "Tạo biểu mẫu", "btn") : null), configTabs("forms", me),
    h("p", { class: "help" }, "Biểu mẫu quy định phiếu có trường nào, xếp ra sao và lấy chỉ tiêu từ đâu. Phiếu mới dùng phiên bản đang hiệu lực; phiếu đã lập giữ phiên bản cũ."),
    filterForm("forms", {}, field("Tìm", h("input", { name: "q", value: p.q ?? "", placeholder: "Mã, tên, mô tả" })), field("Trạng thái", select([["", "Tất cả"], ...v.names.status.filter(([k]) => k !== "SUPERSEDED")], p.status ?? "", { name: "status" })),
      field("Hiện", select([["", "Đang dùng"], ["history", "Đã ngừng sử dụng"], ["all", "Tất cả"]], v.show, { name: "show" }))),
    v.rows.length ? table(["Biểu mẫu", "Đối tượng", "Đang hiệu lực", "Đang soạn"], v.rows.map((r) => h("tr", { class: r.out ? "old" : "" }, h("td", {}, to(r.id, `${r.code} — ${r.title}`)), h("td", {}, r.object ?? "—"),
      h("td", {}, r.eff ? [to(r.eff.id, r.eff.version), ` từ ${day(r.eff.from)}`] : r.out ? [`${r.out.version} `, state(r.out.status, r.out.name)] : "Chưa phát hành"), h("td", {}, r.work ? [to(r.work.id, r.work.version), " ", state(r.work.status, r.work.name)] : "—"))))
      : h("p", { class: "empty" }, "Không có biểu mẫu nào khớp."),
    v.hidden ? h("p", { class: "help" }, `Đang ẩn ${v.hidden} phiên bản đã ngừng sử dụng. `, h("a", { href: "#/forms?show=history" }, "Xem")) : null);
}

// ------------------------------------------------------------------ một phiên bản
export async function formPage(main, id, me) {
  const [v, a, b] = await Promise.all([call(DB01, "qaf_form", { p: { id } }), call(DB01, "qaf_form_use", { p: { id } }), call(DB02, "qaf_form_use", { p: { id } }).catch(() => null)]);
  const used = b === null ? `${a} phiếu ở DB01, chưa đọc được DB02` : `${a + b} phiếu`;
  const run = async (action, more = {}) => {
    const r = await act("qaf_form_action", { id, action, row_version: v.row_version, ...more });
    await saved(r.text);
    if (String(r.id) !== String(id)) location.hash = `#/forms/${r.id}`;
    else await formPage(main, id, me);
  };
  const why = (action, title, messages, label) => button(title, async () => {
    const reply = await ask({ title: `${title}: ${v.name}?`, messages, text: "Lý do", required: action === "retire", choices: [["ok", label ?? title]] });
    if (reply) await run(action, { reason: reply.text });
  }, { class: "plain" });
  const c = v.can;
  const whole = !v.problems.length;
  const again = ["RETIRED", "SUPERSEDED"].includes(v.status);
  fill(main, goneNote("form", v.code, v, () => formPage(main, id, me)), h("header", { class: "head" }, h("h1", {}, `${v.code} — ${v.title} `, state(v.status, `${v.version} · ${v.status_name}`)), h("p", { class: "buttons" }, link("#/forms", "Biểu mẫu"), whole && !v.old ? [link(`#/forms/${id}/trial`, "Nhập thử"), link(`#/forms/${id}/look`, "Xem bố cục")] : null,
    c.copy ? link(`#/forms/new?copy=${id}`, "Sao chép thành biểu mẫu mới") : null, c.new ? button("Tạo phiên bản mới", () => run("new"), { class: "plain small" }) : null, c.new && again ? button("Tạo phiên bản mới từ bản này", () => run("new", { source: true }), { class: "plain small" }) : null)), configTabs("forms", me),
    v.status === "RETIRED" ? h("p", { class: "note" }, "Phiên bản này đã ngừng sử dụng: không lập phiếu mới, không sửa, chỉ để xem lại. Muốn dùng lại nội dung, hãy tạo phiên bản mới từ bản này.") : null,
    v.old ? h("p", { class: "note" }, "Phiên bản này theo khuôn cũ và chỉ để đọc. Bản đã phát hành và phiếu đã lập không thay đổi; phiên bản tiếp theo soạn trên trang này như mọi biểu mẫu khác.") : null,
    list("Cần hoàn thiện trước khi phát hành", v.problems),
    h("section", { class: "card" }, pairs([["Mô tả", v.description], ["Đối tượng kiểm tra", `${v.object} · nhóm tiêu chuẩn ${v.standard_group}`], ["Người soạn", Array.isArray(v.writers) ? v.writers.join(", ") : v.writers], ["Phát hành", who(v.releaser, v.released_at)], ["Hiệu lực từ", day(v.from)], ["Đang dùng", used], ["Ghi chú", v.note]]),
      c.self ? h("p", { class: "note" }, "Bạn đã soạn hoặc sửa phiên bản này nên không được tự phát hành. Cần người khác thực hiện.") : v.status === "REVIEW" && !c.release ? h("p", { class: "help" }, "Đang chờ người có quyền phát hành.") : null,
      h("p", { class: "buttons" }, c.edit ? link(`#/forms/${id}/edit`, "Sửa cấu hình", "btn") : null, c.review && whole ? button("Gửi chờ phát hành", () => run("review"), { class: "plain" }) : null, c.release && whole ? button("Phê duyệt và phát hành", async () => {
        const reply = await ask({ title: `Phát hành ${v.name}?`, messages: ["Phiếu mới sẽ dùng phiên bản này. Phiên bản đã phát hành không sửa được nữa; phiếu đã lập không thay đổi."], choices: [["ok", "Phát hành"]] });
        if (reply) await run("release");
      }) : null, c.back ? why("back", "Trả về Nháp", []) : null,
        c.retire ? why("retire", "Ngừng sử dụng", [v.status === "EFFECTIVE" ? `Biểu mẫu ${v.code} sẽ không lập được phiếu mới cho đến khi có phiên bản khác được phát hành. Phiếu đã lập vẫn xem và xử lý được.` : "Bản nháp được giữ trong lịch sử nhưng không sửa và không phát hành được nữa."]) : null)),
    v.diff ? list(`Khác với ${v.diff.version}`, v.diff.lines.length ? v.diff.lines : ["Không có khác biệt."]) : null,
    h("section", { class: "card" }, h("h2", {}, "Thông tin trên biểu mẫu"), v.groups.map((g) => [h("h3", {}, `${g.title} `, h("span", { class: "help" }, `(${g.view})`)), table(["Trường", "Kiểu", "Nguồn dữ liệu", "Quy tắc", "Cách hiển thị"], g.rows.map((r) => h("tr", {}, h("td", {}, h("b", {}, r.label), r.unit ? ` (${r.unit})` : null, h("small", {}, `${r.key}${r.no ? ` V${r.no}` : ""}`)), h("td", {}, r.type), h("td", {}, r.source),
      h("td", {}, r.rule, r.core ? " (cốt lõi)" : null, h("small", {}, r.note)), h("td", {}, r.widget || "—", h("small", {}, r.view)))))])),
    h("section", { class: "card" }, h("h2", {}, "Chỉ tiêu, điều kiện và quy trình"), h("p", {}, h("b", {}, "Nguồn chỉ tiêu: "), v.source_text), v.indicators.length ? h("ol", {}, v.indicators.map(([k, n]) => h("li", {}, `${n} (${k})`))) : h("p", { class: "help" }, "Chỉ tiêu, giới hạn, phương pháp, số mẫu và Ac/Re được nạp từ tiêu chuẩn phù hợp khi lập phiếu."),
      h("p", {}, h("b", {}, "Điều kiện nhận lô: "), v.conditions.map(([, n]) => n).join("; ") || "—", v.source === "STANDARD" ? "; cộng các điều kiện lô khác của tiêu chuẩn (nếu có)." : "."), h("p", {}, h("b", {}, "Mật độ bảng mẫu: "), v.density),
      h("p", { class: "help" }, "Quy trình: lập, nộp (cấp 1), giám sát (cấp 2), phê duyệt (cấp 3); ba người khác nhau.")),
    h("section", { class: "card" }, h("h2", {}, `Các phiên bản của ${v.code}`), table(["Phiên bản", "Trạng thái", "Hiệu lực từ", "Soạn", "Phát hành"], v.versions.map((x) => h("tr", {}, h("td", {}, x.id === v.id ? h("b", {}, `${x.version} (đang xem)`) : h("a", { href: `#/forms/${x.id}` }, x.version)), h("td", {}, state(x.status, x.name)), h("td", {}, day(x.from) || "—"), h("td", {}, x.author), h("td", {}, x.releaser ?? "—"))))),
    changes(v.history), removeBox("form", v.code, v, "#/forms"));
}

// ------------------------------------------------------------------ tạo biểu mẫu
export async function formNew(main, query) {
  const v = await call(DB01, "qaf_form_form", { p: {} });
  const copy = query.get("copy") ?? "";
  const from = v.sources.find(([k]) => String(k) === copy);
  simpleForm(main, { title: "Tạo biểu mẫu", back: "#/forms", boxes: [["code", "Mã biểu mẫu *", text("", 30, { autocapitalize: "characters", spellcheck: "false" }), "A–Z, 0–9, gạch ngang. Không đổi được sau khi tạo."], ["title", "Tên biểu mẫu *", text("", 200)],
    ["object_type", "Đối tượng kiểm tra *", pickFrom("— Chọn —", v.names.object, from?.[2] ?? ""), "Nguyên liệu dùng tiêu chuẩn STD01, bao bì dùng STD02. Không đổi được sau khi tạo."],
    ["copy", "Bắt đầu từ", pickFrom("Biểu mẫu trống (có sẵn các trường cốt lõi)", v.sources.map(([k, n]) => [k, `Sao chép ${n}`]), from ? copy : ""), "Chỉ sao chép cấu hình, không sao chép phiếu hay kết quả."], ["description", "Mô tả", area("", { maxlength: "2000" })]],
  save: async (values) => { const r = await act("qaf_form_create", values); return { text: r.text, to: `#/forms/${r.id}/edit` }; } });
}

// ------------------------------------------------------------------ soạn cấu hình
const str = (v) => (v === null || v === undefined ? "" : String(v));
const VIEW = [["align", "Căn lề"], ["label", "Vị trí nhãn"], ["unit", "Vị trí đơn vị"]];

export async function formEdit(main, id) {
  const v = await call(DB01, "qaf_form_form", { p: { id } });
  const goods = new Map(v.palette.map((x) => [x.id, x]));
  const code = (i) => `${i.kind}-${i.key}`;
  const source = v.layout;
  const s = { // toàn bộ nội dung đang soạn; màn hình vẽ lại từ đây
    title: source.info.title, description: str(source.info.description), note: str(v.note), density: source.view?.density ?? "", source: source.indicator_source ?? "",
    indicators: (source.indicators ?? []).map((i) => i.par), conditions: Object.fromEntries((source.conditions ?? []).map((c) => [c.code, str(c.par)])),
    groups: source.groups.map((g) => ({ key: g.key, title: g.title, fold: g.view?.fixed ? "fixed" : g.view?.closed ? "closed" : "", items: g.items.map((i) => ({ kind: i.kind, key: i.key, label: str(i.label), required: Boolean(i.required), readonly: Boolean(i.readonly), default: str(i.default), widget: str(i.widget), min: str(i.range?.min), max: str(i.range?.max), view: { ...i.view } })) })),
  };
  let version = v.row_version;
  let errors = v.errors;
  let general = v.general;
  let next = Math.max(0, ...s.groups.map((g) => Number(g.key.slice(1)) || 0)) + 1;
  let first = JSON.stringify(s);
  const shown = new Set(); // phần “Cài đặt”, “Bố cục” đang mở
  const problem = h("div", { role: "alert" });
  const lead = h("div");
  const board = h("div");
  const parts = h("div");
  const listed = (title, items) => list(title, items, "note bad");
  const drawLead = () => fill(lead, listed("Cần hoàn thiện trước khi gửi phát hành", [...general, ...Object.values(errors)]));
  const typed = (e) => (e.target.classList.contains("qdate") ? dateValue(e.target) : e.target.value);

  const fold = (key, title, ...body) => h("details", { open: shown.has(key), ontoggle: (e) => (e.target.open ? shown.add(key) : shown.delete(key)) }, h("summary", {}, title), body);
  const mark = (name) => ({ "data-at": name });
  // Vẽ lại phần nhóm và trường, giữ nút đang bấm để bấm tiếp được bằng bàn phím.
  const redraw = (at) => {
    fill(board, s.groups.map(groupBox));
    const node = at && [...board.querySelectorAll("[data-at]")].find((x) => x.dataset.at === at);
    node?.focus({ preventScroll: true });
    node?.closest(".item, .group")?.scrollIntoView({ block: "nearest" });
  };
  const small = (t, name, work, more = {}) => h("button", { type: "button", class: "plain small", title: name, "aria-label": name, onclick: work, ...more }, t);

  function itemBox(g, i, gi, n) {
    const f = goods.get(code(i));
    const name = i.label || f?.name || i.key;
    const at = (t) => `${code(i)}-${t}`;
    const set = (k) => (e) => { i[k] = typed(e); };
    const flag = (k) => (e) => { i[k] = e.target.value === "1"; };
    const look = (k) => (e) => { if (e.target.value) i.view[k] = e.target.value; else delete i.view[k]; };
    // Qua mép nhóm thì trường chuyển sang nhóm kế bên.
    const shift = (d) => {
      const near = s.groups[gi + d];
      if (g.items[n + d]) [g.items[n], g.items[n + d]] = [g.items[n + d], g.items[n]];
      else if (near) { g.items.splice(n, 1); near.items.splice(d < 0 ? near.items.length : 0, 0, i); }
      redraw(at(d < 0 ? "up" : "down"));
    };
    const facts = !f ? "" : [i.label ? f.name : "", f.type_name ? `${f.type_name}${f.unit ? ` (${f.unit})` : ""}` : "", f.source, f.core ? "cốt lõi" : ""].filter(Boolean).join(" · ");
    const wrong = errors[code(i)];
    const limit = (k) => (f.type === "date" ? dateBox(i[k], { oninput: set(k) }) : text(i[k], 20, { inputmode: "decimal", oninput: set(k) }));
    const standard = () => (f.start ? h("b", {}, "Chọn hoặc lấy ngày hiện tại khi lập phiếu") : f.choices ? select([["", "— Không có —"], ...f.choices], i.default, { oninput: set("default") }) : f.type === "date" ? dateBox(i.default, { oninput: set("default") }) : text(i.default, 500, { oninput: set("default"), ...(f.type === "time" ? { type: "time" } : {}) }));
    const rule = f && i.kind === "field" ? `${f.core || i.required ? "bắt buộc" : "không bắt buộc"}${i.readonly ? ", chỉ đọc" : ""}` : "chỉ hiện, không nhập";
    return h("div", { class: `item${i.kind === "field" ? "" : " shown"}${wrong || !f ? " wrong" : ""}` }, h("div", { class: "head" }, h("div", {}, h("b", {}, name), " ", h("span", { class: "help" }, facts)), h("span", { class: "mover" },
      h("label", { class: "check" }, "Rộng", select(v.names.w, i.view.w ?? "", { oninput: look("w"), "aria-label": `Chiều rộng: ${name}` })),
      small("▲", `Chuyển lên: ${name}`, () => shift(-1), { disabled: !n && !gi, ...mark(at("up")) }), small("▼", `Chuyển xuống: ${name}`, () => shift(1), { disabled: n === g.items.length - 1 && gi === s.groups.length - 1, ...mark(at("down")) }),
      f?.core ? null : small("✕", `Bỏ: ${name}`, () => { g.items.splice(n, 1); redraw(`add-${g.key}`); }))),
    wrong ? h("p", { class: "bad" }, wrong) : null, !f ? h("p", { class: "bad" }, "Trường này không còn dùng được. Hãy bấm ✕ để bỏ.") : [
      fold(at("set"), `Cài đặt · ${rule}`, h("div", { class: "fields" }, field("Tên hiển thị", text(i.label, 200, { placeholder: f.name, oninput: set("label") })), i.kind !== "field" ? h("p", { class: "help" }, `${f.hint}. Chỉ đọc.`) : [
        f.core ? h("div", { class: "field" }, h("span", {}, "Yêu cầu nhập"), h("b", {}, "Luôn bắt buộc khi nộp phiếu")) : field("Yêu cầu nhập", select([["0", "Không bắt buộc"], ["1", "Bắt buộc khi nộp"]], i.required ? "1" : "0", { oninput: flag("required") })),
        f.system ? null : field("Quyền nhập", select([["0", "Cho nhập"], ["1", "Chỉ đọc, dùng giá trị mặc định"]], i.readonly ? "1" : "0", { oninput: flag("readonly") })), f.start ? h("div", { class: "field" }, h("span", {}, "Giá trị mặc định"), standard()) : field("Giá trị mặc định", standard()),
        field("Cách hiển thị", select(v.names.widget.filter(([k]) => v.names.fits[f.type].includes(k)), i.widget || f.widget, { oninput: set("widget") })), f.ranged ? [field("Giá trị nhỏ nhất", limit("min")), field("Giá trị lớn nhất", limit("max"), f.own ? `Thư viện trường: ${f.own}` : null)] : null])),
      fold(at("view"), "Bố cục", h("div", { class: "fields" }, VIEW.filter(([k]) => k !== "unit" || f.unit).map(([k, t]) => field(t, select(v.names[k], i.view[k] ?? "", { oninput: look(k) }))), field("Vị trí trong hàng", select([["", "Nối tiếp"], ["1", "Bắt đầu hàng mới"]], i.view.br ? "1" : "", { oninput: (e) => { if (e.target.value) i.view.br = true; else delete i.view.br; } })),
        field("Trợ giúp dưới ô", text(i.view.help, 300, { oninput: look("help") }))))]);
  }

  function groupBox(g, gi) {
    const used = new Set(s.groups.flatMap((x) => x.items.map(code)));
    const left = v.palette.filter((x) => !used.has(x.id));
    const add = h("select", { "aria-label": `Thêm trường vào nhóm ${g.title}`, ...mark(`add-${g.key}`), onchange: () => {
      const f = goods.get(add.value);
      if (!f) return;
      g.items.push({ kind: f.kind, key: f.key, label: "", required: Boolean(f.core), readonly: false, default: "", widget: f.widget ?? "", min: "", max: "", view: {} });
      redraw(`${f.id}-up`);
    } }, h("option", { value: "" }, "+ Thêm trường vào nhóm này"), [...new Set(left.map((x) => x.set))].map((t) => h("optgroup", { label: t }, left.filter((x) => x.set === t).map((x) => h("option", { value: x.id }, `${x.name}${x.type_name ? ` — ${x.type_name}` : ""}`)))));
    const name = g.title || "chưa đặt tên";
    const swap = (d) => { [s.groups[gi], s.groups[gi + d]] = [s.groups[gi + d], s.groups[gi]]; redraw(`${g.key}-${d < 0 ? "up" : "down"}`); };
    return h("section", { class: "card group" }, h("div", { class: "fields" }, field("Tên nhóm *", text(g.title, 100, { oninput: (e) => (g.title = e.target.value), ...mark(`${g.key}-title`) })), field("Thu gọn nhóm", select([["", "Thu gọn được, mở sẵn"], ["closed", "Thu gọn được, đóng sẵn"], ["fixed", "Luôn mở"]], g.fold, { oninput: (e) => (g.fold = e.target.value) })),
      h("p", { class: "buttons" }, small("▲ Nhóm", `Chuyển nhóm lên: ${name}`, () => swap(-1), { disabled: !gi, ...mark(`${g.key}-up`) }), small("▼ Nhóm", `Chuyển nhóm xuống: ${name}`, () => swap(1), { disabled: gi === s.groups.length - 1, ...mark(`${g.key}-down`) }),
        g.items.length ? null : small("Bỏ nhóm", `Bỏ nhóm: ${name}`, () => { s.groups.splice(gi, 1); redraw(); }))),
    errors[g.key] ? h("p", { class: "bad" }, errors[g.key]) : null, g.items.map((i, n) => itemBox(g, i, gi, n)), add);
  }

  const parName = (k) => nameOf(v.pars, k, "không còn dùng được");
  const drawParts = () => {
    const own = s.source === "FORM";
    const left = v.pars.filter(([k]) => !s.indicators.includes(k));
    const add = select([["", "+ Thêm chỉ tiêu"], ...left.map(([k, n]) => [k, `${k} — ${n}`])], "", { "aria-label": "Thêm chỉ tiêu", onchange: () => { if (add.value) { s.indicators.push(add.value); drawParts(); } } });
    const swap = (n, d) => { [s.indicators[n], s.indicators[n + d]] = [s.indicators[n + d], s.indicators[n]]; drawParts(); };
    fill(parts, h("div", { class: "fields" }, field("Nguồn chỉ tiêu *", select(v.names.indicator_source, s.source, { oninput: (e) => { s.source = e.target.value; drawParts(); } })), field("Mật độ bảng mẫu", select(v.names.density, s.density, { oninput: (e) => (s.density = e.target.value) }))),
      own ? [s.indicators.length ? h("ol", {}, s.indicators.map((k, n) => h("li", {}, `${parName(k)} (${k}) `, h("span", { class: "mover" }, small("▲", `Chuyển lên: ${parName(k)}`, () => swap(n, -1), { disabled: !n }), small("▼", `Chuyển xuống: ${parName(k)}`, () => swap(n, 1), { disabled: n === s.indicators.length - 1 }), small("✕", `Bỏ: ${parName(k)}`, () => { s.indicators.splice(n, 1); drawParts(); }))))) : null, add] : h("p", { class: "help" }, "Chỉ tiêu lấy từ tiêu chuẩn phù hợp khi lập phiếu."),
      h("h3", {}, "Điều kiện nhận lô"), h("div", { class: "fields" }, v.names.condition.map(([k, t]) => field(`${t} *`, pickFrom("— Chọn —", [...v.pars, ...(s.conditions[k] && !v.pars.some(([p]) => p === s.conditions[k]) ? [[s.conditions[k], `${s.conditions[k]} (không còn dùng được)`]] : [])], s.conditions[k])))));
    [...parts.lastElementChild.querySelectorAll("select")].forEach((el, n) => { el.oninput = () => { s.conditions[v.names.condition[n][0]] = el.value; }; });
  };

  const send = async (go) => {
    fill(problem);
    let r;
    const was = JSON.stringify(s);
    try {
      r = await during(act("qaf_form_save", { id, row_version: version, note: s.note, layout: {
        info: { title: s.title, description: s.description }, view: { density: s.density }, indicator_source: s.source, indicators: s.indicators, conditions: s.conditions,
        groups: s.groups.map((g) => ({ key: g.key, title: g.title, view: { fixed: g.fold === "fixed", closed: g.fold === "closed" }, items: g.items.map(({ min, max, ...i }) => ({ ...i, range: { min, max } })) })),
      } }));
    } catch (e) {
      fill(problem, h("p", { class: "bad" }, lines(e).join(" ")));
      return;
    }
    version = r.row_version;
    first = was;
    ({ errors, general } = r);
    drawLead();
    redraw();
    await saved(r.text);
    if (!main.isConnected || JSON.stringify(s) !== first) return; // người dùng đã gõ tiếp trong lúc lưu
    if (go && r.ready) location.hash = `#/forms/${id}/${go}`;
    else if (!r.ready) lead.scrollIntoView({ block: "center" });
  };

  drawLead();
  redraw();
  drawParts();
  fill(main, h("header", { class: "head" }, h("h1", {}, `Cấu hình ${v.name} `, state("DRAFT", "Nháp")), link("#/fields", "Thư viện trường")), legend(), lead,
    h("section", { class: "card" }, h("div", { class: "fields" }, field("Tên biểu mẫu *", text(s.title, 200, { oninput: (e) => (s.title = e.target.value) })), field("Mô tả", area(s.description, { maxlength: "2000", oninput: (e) => (s.description = e.target.value) })), field("Ghi chú phiên bản", text(s.note, 500, { oninput: (e) => (s.note = e.target.value) })),
      h("div", { class: "field auto" }, h("span", {}, "Đối tượng kiểm tra"), h("b", {}, `${v.object} · ${source.standard_group}`)))),
    h("h2", {}, "1. Nhóm và trường thông tin"), h("p", { class: "help" }, "Thứ tự ở đây là thứ tự trên phiếu. Bấm ▲ ▼ để đổi chỗ; qua mép nhóm thì trường sang nhóm kế bên. Trường cốt lõi không bỏ được. Ngày sản xuất, số lô, số lượng và đơn vị luôn nhập ở khối “Thông tin lô sản xuất”."),
    h("p", { class: "help" }, "Chiều rộng: Auto theo kiểu dữ liệu, XS 65px, S 100px, M 145px, L 220px, XL 320px, FULL cả hàng. Trên điện thoại ô tự giãn. Thiếu trường cần dùng? Thêm ở Thư viện trường và phát hành trước."), board,
    h("p", {}, button("+ Thêm nhóm", async () => { const key = `g${next++}`; s.groups.push({ key, title: "", fold: "", items: [] }); redraw(`${key}-title`); }, { class: "plain" })),
    h("section", { class: "card" }, h("h2", {}, "2. Chỉ tiêu và điều kiện"), h("p", { class: "help" }, "Giới hạn, số mẫu, AQL và Ac/Re luôn lấy từ tiêu chuẩn, không khai báo ở đây."), parts),
    h("div", { class: "bar" }, button("Lưu bản nháp", () => send()), button("Lưu và nhập thử", () => send("trial"), { class: "plain" }), button("Lưu và xem bố cục", () => send("look"), { class: "plain" }), link(`#/forms/${id}`, "Đóng", "btn plain"), problem));
  guard(() => main.isConnected && JSON.stringify(s) !== first);
}

// ------------------------------------------------------------------ nhập thử và xem bố cục
const picks = (v, query) => {
  const factory = select(v.factories, query.get("factory") ?? v.factories[0]?.[0]);
  const object = select(v.objects, query.get("package") ?? v.pick);
  return { factory, object, boxes: [field("Nhà máy *", factory), field(`${v.object} *`, object)], where: () => `factory=${encodeURIComponent(factory.value)}&package=${encodeURIComponent(object.value)}` };
};

export async function formTrial(main, id, query) {
  if (query.get("package")) return recordPage(main, id, { fields: { factory: query.get("factory") ?? "", package: query.get("package") }, bare: query.get("bare") === "1" });
  const v = await call(DB01, "qaf_form_trial", { p: { id } });
  const p = picks(v, query);
  fill(main, h("h1", {}, `Nhập thử ${v.name}`), h("p", {}, v.title), h("p", { class: "help" }, "Chọn dữ liệu để hệ thống nạp thử tiêu chuẩn, số mẫu, Ac/Re và cho nhập kết quả. Không tạo phiếu, không lưu gì."),
    h("section", { class: "card" }, h("div", { class: "fields" }, p.boxes), h("p", { class: "buttons" }, button("Mở biểu mẫu thử", async () => { location.hash = `#/forms/${id}/trial?${p.where()}`; }), link(`#/forms/${id}`, "Về biểu mẫu", "btn plain"))));
}

const SIZES = [[1920, 1000, "Màn hình lớn 1920"], [1366, 768, "Laptop 1366"], [375, 780, "Điện thoại 375"]];
export async function formLook(main, id, query) {
  const v = await call(DB01, "qaf_form_trial", { p: { id } });
  const p = picks(v, query);
  const frame = h("iframe", { title: "Bố cục biểu mẫu" });
  const box = h("div", { class: "look" }, frame);
  const tabs = SIZES.map(([w, height, name]) => h("button", { type: "button", class: "tab", onclick: () => set(w, height) }, name));
  const set = (w, height) => {
    const k = Math.min(1, (box.parentNode?.clientWidth || 1248) / w);
    Object.assign(frame.style, { width: `${w}px`, height: `${height}px`, transform: `scale(${k})` });
    Object.assign(box.style, { width: `${w * k}px`, height: `${height * k}px` });
    tabs.forEach((t, n) => { t.classList.toggle("on", SIZES[n][0] === w); t.setAttribute("aria-pressed", String(SIZES[n][0] === w)); });
  };
  // Địa chỉ có “?look” để trình duyệt không coi là trang tự lồng chính nó.
  const show = () => { frame.src = `${location.pathname}?look#/forms/${id}/trial?bare=1&${p.where()}`; };
  p.factory.onchange = p.object.onchange = () => { frame.src = "about:blank"; setTimeout(show, 0); };
  fill(main, h("header", { class: "head" }, h("h1", {}, `Bố cục ${v.name}`), link(`#/forms/${id}`, "Về biểu mẫu")), h("p", { class: "help" }, "Trang nhập thử thật trong khung có đúng chiều rộng đã chọn. Không tạo phiếu, không lưu gì."), h("div", { class: "fields" }, p.boxes), h("nav", { class: "tabs" }, tabs), box);
  show();
  requestAnimationFrame(() => set(1366, 768));
}

import { call, createRecord, DB01, findRecord, myWork, RecordList } from "./router.js";
import { $, ask, fill, badge, button, CONCLUSION, dateBox, day, field, h, isoOf, partial, rev, say, select, STATUS, table, time } from "./ui.js";

let choices = null;
export const forgetChoices = () => (choices = null);
export const loadChoices = async () => (choices ??= await call(DB01, "qaf_choices"));

// Mục đang lọc nhưng không còn chọn được (đã ngừng dùng) vẫn phải hiện trong ô lọc, không để ô ghi “Tất cả”.
export const known = (options, value) => (value && !options.some(([k]) => String(k) === String(value)) ? [...options, [value, "Mục đã ngừng dùng"]] : options);

const TODO = {
  returned: ["Bị trả lại, cần sửa", "Sửa và nộp lại"], reopened: ["Mở lại, cần nhập", "Nhập và nộp"], draft: ["Đang nhập", "Nhập tiếp"],
  check: ["Chờ tôi giám sát", "Giám sát"], approve: ["Chờ tôi phê duyệt", "Phê duyệt"], stuck: ["Cần trả lại vì tiêu chuẩn đã thu hồi", "Xem và trả lại"],
};
const FOLLOW = {
  waiting: ["Đã nộp, đang chờ người khác", "Xem"], done: ["Đã hoàn thành", "Xem"], old: ["Phiếu cũ thiếu kết luận, chỉ trả lại được", "Xem và trả lại"],
  blocked: ["Phiếu của tôi ở nhà máy chưa được giao quyền nhập", "Xem"],
};
const KINDS = { ...TODO, ...FOLLOW };
const link = (r, text) => h("a", { href: `#/record/${r.id}`, class: "code" }, text ?? r.record);
const conclusion = (r) => r.conclusion ?? (r.chosen ? `Đang chọn: ${r.chosen}` : "");

export async function workPage(main, query) {
  const kind = query.get("kind") ?? "";
  const data = await myWork(kind ? { kind } : {});
  const total = Object.keys(TODO).reduce((n, k) => n + (data.counts[k] ?? 0), 0);
  const tab = (k, label, n) => h("a", { href: k ? `#/work?kind=${k}` : "#/work", class: k === kind ? "tab on" : "tab" }, `${label} (${n})`);
  fill(main, 
    h("h1", {}, "Công việc của tôi"),
    partial(data.missing),
    data.noFactory.length ? h("p", { class: "msg" }, `Tài khoản có quyền ${data.noFactory.join(", ")} nhưng chưa được giao nhà máy nào cho việc này. Hãy báo người quản lý tài khoản.`) : null,
    h("nav", { class: "tabs" }, tab("", "Tất cả việc cần xử lý", total), Object.entries(KINDS).filter(([k]) => data.counts[k] || k === kind).map(([k, [label]]) => tab(k, label, data.counts[k] ?? 0))),
    data.rows.length
      ? table(["Phiếu", "Việc cần làm", "Biểu mẫu", "Đối tượng", "Lô", "Nhà máy", "Kết luận", "Cập nhật"], data.rows.map((r) =>
          h("tr", {}, h("td", {}, link(r)), h("td", {}, h("a", { href: `#/record/${r.id}`, class: "btn small" }, KINDS[r.kind]?.[1] ?? "Xem"), h("small", {}, KINDS[r.kind]?.[0])), h("td", {}, r.form), h("td", {}, r.object),
            h("td", {}, r.lots), h("td", {}, r.factory), h("td", {}, conclusion(r)), h("td", {}, time(r.updated)))))
      : h("p", { class: "empty" }, kind ? "Không có phiếu nào ở mục này." : "Không có việc nào đang chờ bạn."),
  );
}

async function newRecord() {
  const c = await loadChoices();
  const own = c.items.filter((i) => i.type === "FAC" && c.entry_factories.includes(i.id));
  if (!own.length) throw new Error("Tài khoản của bạn chưa được giao nhà máy để lập phiếu.");
  if (!c.forms.length) throw new Error("Chưa có biểu mẫu nào đang hiệu lực.");
  const form = select(c.forms.map((f) => [f.code, `${f.code} — ${f.title}`]), c.forms[0].code);
  const factory = select(own.map((i) => [i.id, i.name]), own[0].id);
  const object = select([], "");
  const objects = () => {
    const type = c.forms.find((f) => f.code === form.value).object_type;
    object.replaceChildren(h("option", { value: "" }, "— Chọn —"), ...c.items.filter((i) => i.type === type).map((i) => h("option", { value: String(i.id) }, `${i.code} — ${i.name}`)));
  };
  form.addEventListener("change", objects);
  objects();
  const request = crypto.randomUUID(); // cùng một mã cho mọi lần bấm trong hộp này: không tạo hai phiếu
  const error = h("p", { class: "bad", role: "alert" });
  const dialog = h("dialog", { onclose: () => dialog.remove() }, h("h2", {}, "Lập phiếu mới"), field("Biểu mẫu *", form), field("Nhà máy *", factory), field("Đối tượng kiểm tra *", object), error,
    h("p", { class: "buttons" }, button("Lập phiếu", async () => {
      if (!object.value) { error.textContent = "Hãy chọn đối tượng kiểm tra."; return; }
      try {
        const made = await createRecord({ form: form.value, factory: factory.value, package: object.value }, request);
        dialog.close();
        location.hash = `#/record/${made.id}`;
      } catch (e) { error.textContent = e.message; }
    }), h("button", { type: "button", class: "plain", onclick: () => dialog.close() }, "Đóng")));
  document.body.append(dialog);
  dialog.showModal();
}

export async function recordsPage(main, query, me) {
  const c = await loadChoices();
  const of = (type) => [["", "Tất cả"], ...c.items.filter((i) => type.includes(i.type)).map((i) => [i.id, i.type === "FAC" ? i.name : `${i.code} — ${i.name}`])];
  const text = (name, hint) => h("input", { name, value: query.get(name) ?? "", placeholder: hint });
  const pick = (name, options) => select(known(options, query.get(name)), query.get(name) ?? "", { name });
  const form = h("form", { class: "filter", onsubmit: (event) => {
    event.preventDefault();
    const values = [...new FormData(event.target)].filter(([, v]) => v !== "").map(([k, v]) => [k, k === "from" || k === "to" ? isoOf(v) : v]);
    if (values.some(([, v]) => v === "")) { say("Ngày không hợp lệ, hãy nhập dd/mm/yyyy (ví dụ 28/12/2026).", true); return; }
    const q = new URLSearchParams(values);
    location.hash = `#/records?${q}`;
  } },
    field("Tìm", text("q", "Mã phiếu, tên, COA, container")), field("Lô", text("lot", "Mã lô hoặc số lô")),
    field("Từ ngày", dateBox(query.get("from"), { name: "from" })), field("đến ngày", dateBox(query.get("to"), { name: "to" })), field("Tính theo", pick("by", [["", "Ngày nhận"], ["inspection", "Ngày kiểm tra"]])),
    field("Nhà máy", pick("factory", of(["FAC"]))), field("Đối tượng", pick("object", of(["PKG", "MAT"]))), field("Nhà cung cấp", pick("supplier", of(["ORG"]))),
    field("Biểu mẫu", pick("form", [["", "Tất cả"], ...c.all_forms.map((f) => [f, f])])), field("Trạng thái", pick("status", [["", "Tất cả hiện hành"], ...Object.entries(STATUS)])),
    field("Kết luận", pick("conclusion", [["", "Tất cả"], ...Object.entries(CONCLUSION)])),
    h("p", { class: "buttons" }, h("button", {}, "Lọc"), h("a", { href: "#/records", class: "btn plain" }, "Bỏ lọc")));
  const list = new RecordList(Object.fromEntries(query));
  const body = h("tbody");
  const count = h("p", { class: "count" });
  const warn = h("div");
  const more = button("Xem thêm", () => next(), { class: "plain" });
  const next = async () => {
    for (const r of await list.next(20)) {
      body.append(h("tr", {}, h("td", {}, link(r)), h("td", {}, day(r.received)), h("td", {}, r.form), h("td", {}, r.object), h("td", {}, r.lots), h("td", {}, r.supplier), h("td", {}, r.factory), h("td", {}, badge(r.status, r.status_name)), h("td", {}, conclusion(r))));
    }
    warn.replaceChildren(partial(list.missing) ?? "");
    count.textContent = `${body.children.length} / ${list.total} phiếu`;
    more.hidden = !list.more;
  };
  // Đọc hết danh sách theo bộ lọc đang xem rồi mới tạo tệp, không chỉ phần đã hiện trên màn hình.
  const exportList = async (format) => {
    const { hand, LIST_MOST, makeList } = await import("./export.js");
    say("Đang tạo tệp…");
    const whole = new RecordList(Object.fromEntries(query)), ids = [];
    while (ids.length < LIST_MOST) { const rows = await whole.next(200); if (!rows.length) break; ids.push(...rows.map((r) => r.id)); }
    if (whole.missing.length) throw new Error(`Không đọc được ${whole.missing.join(", ")} nên không tạo tệp: danh sách phải có đủ hai Database. Hãy thử lại sau.`);
    if (!ids.length) throw new Error("Không có phiếu nào để xuất.");
    if (whole.total > LIST_MOST && !(await ask({ title: "Danh sách dài hơn một tệp", messages: [`Có ${whole.total.toLocaleString("vi-VN")} phiếu. Tệp danh sách chỉ nhận ${LIST_MOST.toLocaleString("vi-VN")} phiếu đầu theo thứ tự đang xem. Để có đủ, hãy lọc hẹp hơn hoặc dùng “Xuất dữ liệu tổng hợp”.`], choices: [["ok", "Xuất phần đầu"]] }))) return;
    const { name, blob } = await makeList(ids.slice(0, LIST_MOST), format, { form: query.get("form") ?? "", filters: query.toString() });
    hand(name, blob);
    say(`Đã tạo tệp ${name}, ${Math.min(ids.length, LIST_MOST)} phiếu.`);
  };
  const whole = new URLSearchParams(query); // trang dữ liệu tổng hợp gọi loại ngày bằng tên khác
  if (whole.get("by")) { whole.set("date_kind", whole.get("by")); whole.delete("by"); }
  const exports = h("p", { class: "buttons" }, button("Xuất Excel", () => exportList("xlsx"), { class: "plain small" }), button("Xuất PDF", () => exportList("pdf"), { class: "plain small" }),
    me.perms.includes("iqc.export_dataset") ? h("a", { href: `#/dataset?${whole}`, class: "btn plain small" }, "Xuất dữ liệu tổng hợp") : null);
  fill(main, h("header", { class: "head" }, h("h1", {}, "Phiếu kiểm tra"), me.perms.includes("iqc.add_iqcrecord") ? button("Lập phiếu mới", newRecord) : null),
    h("details", { open: [...query.keys()].length > 0 }, h("summary", {}, "Tìm và lọc"), form), warn, exports, count,
    h("div", { class: "scroll" }, h("table", {}, h("thead", {}, h("tr", {}, ["Phiếu", "Ngày nhận", "Biểu mẫu", "Đối tượng", "Lô", "Nhà cung cấp", "Nhà máy", "Trạng thái", "Kết luận"].map((t) => h("th", {}, t)))), body)), more);
  await next();
}

export async function openCode() {
  const answer = await ask({ title: "Mở phiếu theo mã", text: "Mã phiếu", required: true, choices: [["ok", "Mở"]] });
  if (!answer) return;
  const id = await findRecord(answer.text.trim().toUpperCase());
  if (id) location.hash = `#/record/${id}`;
  else say("Không tìm thấy phiếu có mã này.", true);
}

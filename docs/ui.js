// Dựng giao diện bằng phần tử, không ghép chuỗi HTML: dữ liệu người dùng luôn là chữ.
export function h(tag, props = {}, ...children) {
  const node = document.createElement(tag);
  for (const [key, value] of Object.entries(props ?? {})) {
    if (value === null || value === undefined || value === false) continue;
    if (key.startsWith("on")) node.addEventListener(key.slice(2), value);
    else if (key === "class") node.className = value;
    else if (key === "data") Object.assign(node.dataset, value);
    else if (key in node && typeof value !== "string") node[key] = value;
    else node.setAttribute(key, value === true ? "" : value);
  }
  node.append(...children.flat(Infinity).filter((c) => c !== null && c !== undefined && c !== false && c !== ""));
  return node;
}

// replaceChildren viết chữ “null” cho phần trống, nên luôn đi qua đây.
export const fill = (node, ...children) => node.replaceChildren(...children.flat(Infinity).filter((c) => c !== null && c !== undefined && c !== false && c !== ""));
export const $ = (id) => document.getElementById(id);
const pad = (n) => String(n).padStart(2, "0");
export const rev = (n) => `R${pad(n)}`;
export const day = (iso) => (iso ? iso.slice(0, 10).split("-").reverse().join("/") : "");
// Ngày giờ: dd/mm/yyyy HH:mm:ss, giờ Việt Nam, không phụ thuộc ngôn ngữ của trình duyệt.
const CLOCK = new Intl.DateTimeFormat("en-GB", { timeZone: "Asia/Ho_Chi_Minh", day: "2-digit", month: "2-digit", year: "numeric", hour: "2-digit", minute: "2-digit", second: "2-digit", hourCycle: "h23" });
export const time = (iso) => (iso ? CLOCK.format(new Date(iso)).replace(",", "") : "");

// Ô ngày dùng chung: luôn đọc và gõ dd/mm/yyyy (gõ liền 8 số cũng được); nút lịch điền vào cùng ô. Gửi đi dạng yyyy-mm-dd, Database kiểm tra lại.
export function isoOf(text) {
  const t = text.trim();
  const m = /^(\d{4})-(\d\d)-(\d\d)$/.exec(t);
  const [d, mo, y] = m ? [m[3], m[2], m[1]] : (/^(\d{1,2})\/(\d{1,2})\/(\d{4})$/.exec(t) ?? /^(\d\d)(\d\d)(\d{4})$/.exec(t) ?? []).slice(1);
  if (!y || y < 1900 || y > 2199) return "";
  const date = new Date(Date.UTC(+y, mo - 1, +d));
  return date.getUTCMonth() === mo - 1 && date.getUTCDate() === +d ? date.toISOString().slice(0, 10) : "";
}
export const dateValue = (el) => isoOf(el.value) || el.value.trim(); // ngày sai thì gửi nguyên chữ để Database báo lỗi
export const halfDate = () => { const el = document.activeElement; return Boolean(el?.classList.contains("qdate") && el.value.trim() && !isoOf(el.value)); };
export function dateBox(iso, { oninput, ...props } = {}) {
  const mark = () => box.classList.toggle("wrong", Boolean(box.value.trim()) && !isoOf(box.value));
  const tidy = () => { if (isoOf(box.value)) box.value = day(isoOf(box.value)); };
  const box = h("input", { ...props, class: "qdate", type: "text", inputmode: "numeric", placeholder: "dd/mm/yyyy", maxlength: "10", autocomplete: "off", value: day(iso ?? ""),
    oninput: (event) => {
      if (event.inputType?.startsWith("insert") && /^(\d{2}|\d{2}\/\d{2})$/.test(box.value) && box.selectionStart === box.value.length) box.value += "/";
      if (/^(\d{8}|\d{4}-\d\d-\d\d)$/.test(box.value)) tidy();
      if (!box.value.trim() || isoOf(box.value)) { mark(); oninput?.(event); }
    },
    onchange: (event) => { tidy(); mark(); if (box.classList.contains("wrong")) oninput?.(event); } });
  const pick = h("input", { type: "date", class: "pick", tabindex: "-1", "aria-hidden": "true", onchange: () => { if (pick.value) { box.value = day(pick.value); mark(); oninput?.({ target: box }); } } });
  return h("span", { class: "dt" }, box, pick, h("button", { type: "button", "aria-label": "Mở lịch", tabindex: "-1", onclick: () => { pick.value = isoOf(box.value); if (pick.showPicker) pick.showPicker(); else pick.focus(); } }, "\u{1F4C5}"));
}

export const STATUS = {
  DRAFT: "Nháp", SUBMITTED: "Đã nộp", CHECKED: "Đã giám sát", APPROVED: "Đã phê duyệt",
  RETURNED: "Bị trả lại", REOPENED: "Mở lại", SUPERSEDED: "Đã thay thế", CANCELLED: "Đã hủy",
};
export const RESULT = { PASS: "Đạt", FAIL: "Không đạt", NA: "N/A", INCOMPLETE: "Chưa đủ", NO_STANDARD: "Thiếu tiêu chuẩn" };
export const CONCLUSION = { ACCEPT: "Đạt", CONDITIONAL: "Tạm chấp nhận", PARTIAL: "Tạm chấp nhận một phần", REJECT: "Không đạt" };
export const LEVEL = { 1: "Kiểm tra bởi", 2: "Giám sát bởi", 3: "Duyệt bởi" };

export const badge = (status, text) => h("span", { class: `st st-${status}` }, text ?? STATUS[status] ?? status);

export function say(text, bad = false) {
  const box = $("message");
  const line = h("p", { class: bad ? "msg bad" : "msg good" }, text);
  box.replaceChildren(line);
  if (!bad) setTimeout(() => line.remove(), 6000);
}
export const lines = (error) => (Array.isArray(error.details) && error.details.length ? error.details : String(error.message).split("\n"));
export const fail = (error) => say(lines(error).join(" "), true);
export const partial = (missing) =>
  missing.length ? h("p", { class: "msg bad" }, `Dữ liệu chưa đầy đủ: không đọc được ${missing.join(", ")}. Số lượng dưới đây chỉ là của Database còn lại.`) : null;

// Khóa nút trong lúc gửi để không bấm hai lần.
export const button = (text, work, props = {}) =>
  h("button", {
    type: "button", ...props,
    onclick: async (event) => {
      const b = event.currentTarget;
      b.disabled = true;
      document.querySelector("#message .bad")?.remove(); // lỗi của lần bấm trước không còn đúng nữa
      try {
        await work();
      } catch (error) {
        fail(error);
      } finally {
        b.disabled = false;
      }
    },
  }, text);

// Nhãn có dấu * là ô bắt buộc nhập: nền vàng nhạt. Ô không bắt buộc: nền trắng.
export function field(label, input, note) {
  return h(input.classList.contains("seg") ? "div" : "label", { class: / \*( |$)/.test(label) ? "field need" : "field" }, h("span", {}, label), input, note ? h("small", {}, note) : null);
}

export const select = (options, value, props = {}) => {
  const node = h("select", props, options.map(([v, t]) => h("option", { value: String(v) }, t)));
  node.value = value ?? "";
  return node;
};

// “Nút chọn trực tiếp”: các nút bấm thay cho danh sách thả xuống. Dùng như một ô thường: có value đọc và ghi được.
let group = 0;
export const choice = (options, value, { oninput, id = `choice-${(group += 1)}`, ...props } = {}) => {
  const name = `${id}-${(group += 1)}`;
  const dots = [...options, ["", "Chưa chọn"]].map(([v], n) => h("input", { type: "radio", name, id: `${id}-${n}`, value: String(v), onchange: (e) => oninput?.({ target: node, type: e.type }) }));
  const node = h("span", { class: "seg", role: "radiogroup", ...props }, dots.map((dot, n) => h("label", {}, dot, h("span", {}, options[n]?.[1] ?? "Chưa chọn"))));
  Object.defineProperty(node, "value", { get: () => dots.find((d) => d.checked)?.value ?? "", set: (v) => { (dots.find((d) => d.value === String(v ?? "")) ?? dots.at(-1)).checked = true; } });
  node.focus = () => (dots.find((d) => d.checked) ?? dots[0]).focus();
  node.value = value;
  return node;
};

// Hộp hỏi. Trả về {choice, text} hoặc null nếu đóng.
export function ask({ title, messages = [], choices, text, required = false, closeText = "Đóng" }) {
  return new Promise((resolve) => {
    const input = text ? h("textarea", { rows: "3", maxlength: "1000" }) : null;
    const error = h("p", { class: "bad", role: "alert" });
    let answer = null;
    const dialog = h("dialog", { onclose: () => { dialog.remove(); resolve(answer); } },
      h("h2", {}, title), messages.map((m) => h("p", {}, m)), text ? field(required ? `${text} *` : text, input) : null, error,
      h("p", { class: "buttons" },
        choices.map(([value, label, kind]) => h("button", { type: "button", class: kind ?? "", onclick: () => {
          if (required && !input.value.trim()) { error.textContent = `${text}: bắt buộc nhập.`; input.focus(); return; }
          answer = { choice: value, text: input?.value ?? "" };
          dialog.close();
        } }, label)),
        h("button", { type: "button", class: "plain", onclick: () => dialog.close() }, closeText)));
    document.body.append(dialog);
    dialog.showModal();
    (input ?? dialog.querySelector("button")).focus();
  });
}

export const table = (head, rows, cls = "") =>
  h("div", { class: "scroll" }, h("table", { class: cls }, h("thead", {}, h("tr", {}, head.map((t) => h("th", {}, t)))), h("tbody", {}, rows)));

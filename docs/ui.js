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
export const time = (iso) =>
  iso ? new Date(iso).toLocaleString("vi-VN", { timeZone: "Asia/Ho_Chi_Minh", day: "2-digit", month: "2-digit", year: "numeric", hour: "2-digit", minute: "2-digit" }) : "";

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
  return h("label", { class: / \*( |$)/.test(label) ? "field need" : "field" }, h("span", {}, label), input, note ? h("small", {}, note) : null);
}

export const select = (options, value, props = {}) => {
  const node = h("select", props, options.map(([v, t]) => h("option", { value: String(v) }, t)));
  node.value = value ?? "";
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

// Xóa vào Thùng rác và khôi phục. Chỉ tài khoản Quản trị hệ thống đã được cấp quyền xóa mới thấy nút; Database kiểm tra lại từng lần gọi.
import { DATABASES } from "./config.js";
import { call, DB01, DB02, dbOf } from "./router.js";
import { saved } from "./catalog.js";
import { forgetChoices } from "./lists.js";
import { ask, badge, button, fill, h, partial, say, table, time } from "./ui.js";

let me = null;
export const setOwner = (account) => (me = account);
export const canDelete = () => Boolean(me?.perms.includes("core.delete_data"));

const KIND = { record: "Phiếu kiểm tra", master: "Danh mục", standard: "Tiêu chuẩn", sampling: "Kế hoạch lấy mẫu", form: "Biểu mẫu", field: "Trường" };
const EFFECT = {
  record: "Phiếu và mọi Revision biến khỏi danh sách, việc cần làm, Dashboard và tệp xuất.",
  master: "Mục này không còn trong danh sách và không chọn được nữa. Phiếu và tiêu chuẩn đã dùng vẫn đọc được tên.",
  standard: "Phiếu mới và phiếu đang làm không còn dùng tiêu chuẩn này. Phiếu đã phê duyệt giữ nguyên kết quả.",
  sampling: "Không chọn được cho tiêu chuẩn mới. Tiêu chuẩn đang dùng và phiếu cũ giữ nguyên.",
  form: "Không lập được phiếu mới bằng biểu mẫu này. Phiếu đã lập vẫn xem và xử lý được.",
  field: "Không chọn được cho biểu mẫu mới. Biểu mẫu đang dùng và phiếu cũ giữ nguyên.",
};
const PAGE = { master: (r) => `#/master/${encodeURIComponent(r)}`, field: (r) => `#/fields/${encodeURIComponent(r)}` };
const homeOf = (kind, ref) => (kind === "record" ? dbOf(ref) : DB01);

// Hỏi lại, xóa, rồi gọi done. Trả về true khi đã xóa.
async function remove(kind, ref, done) {
  const p = { kind, ref: String(ref) };
  const main = await call(homeOf(kind, ref), "qaf_delete_check", { p });
  const messages = [`${main.name ?? ""}${main.status ? ` (${main.status})` : ""}`, EFFECT[kind]];
  if (kind === "record") {
    if (main.revisions > 1) messages.push(`Phiếu có ${main.revisions} Revision, xóa cùng lúc.`);
    if (main.approved) messages.push("Lưu ý: phiếu này đã được phê duyệt.");
  } else {
    // Số phiếu đang dùng nằm ở cả hai Database. Không đọc được bên kia thì nói rõ, không ghi số thiếu.
    const far = await call(DB02, "qaf_delete_check", { p }).catch(() => null);
    const used = main.uses.map(([t, n]) => `${n} ${t}`);
    if (main.records + (far?.records ?? 0)) used.push(`${main.records + (far?.records ?? 0)} phiếu${far ? "" : " ở DB01"}`);
    messages.push(used.length ? `Đang được dùng ở: ${used.join(", ")}.` : "Chưa được dùng ở đâu.");
    if (!far) messages.push("Chưa đọc được DB02 nên số phiếu có thể thiếu.");
  }
  messages.push("Mục đã xóa nằm trong Thùng rác và khôi phục được. Lần xóa được ghi nhật ký.");
  const answer = await ask({ title: `Xóa ${KIND[kind].toLowerCase()} ${main.code}?`, messages, text: "Lý do xóa", required: true, choices: [["ok", "Xóa", "danger"]] });
  if (!answer) return false;
  await call(homeOf(kind, ref), "qaf_delete", { p: { ...p, reason: answer.text } });
  if (kind === "record") { forgetChoices(); say(`Đã xóa phiếu ${main.code}. Có thể khôi phục ở Thùng rác.`); }
  else await saved(`Đã xóa ${main.code}. Có thể khôi phục ở Thùng rác.`);
  await done();
  return true;
}

async function restore(kind, ref, code, done) {
  await call(homeOf(kind, ref), "qaf_restore", { p: { kind, ref: String(ref) } });
  if (kind === "record") { forgetChoices(); say(`Đã khôi phục phiếu ${code}.`); }
  else await saved(`Đã khôi phục ${code}.`);
  await done();
}

export const removeButton = (kind, ref, done) => (canDelete() ? button("Xóa", () => remove(kind, ref, done), { class: "danger small" }) : null);
// Cuối trang của một danh mục, tiêu chuẩn, biểu mẫu, trường; list: nơi quay về sau khi xóa.
export const removeBox = (kind, ref, v, list) => (canDelete() && !v.gone && !v.system ? h("p", { class: "buttons remove" }, removeButton(kind, ref, () => { location.hash = list; })) : null);
// Đầu trang của mục đã xóa. Đặt trước mọi phần khác: style.css ẩn các nút sửa phía sau dòng này.
export const goneNote = (kind, ref, v, again) => (v.gone ? h("div", { class: "note bad gone" }, h("b", {}, "Mục này đã bị xóa và đang ở Thùng rác."), h("p", {}, `${v.gone.by}, ${time(v.gone.at)}. Lý do: ${v.gone.reason}`),
  canDelete() ? button("Khôi phục", () => restore(kind, ref, ref, again), { class: "plain small" }) : null) : null);

export async function trashPage(main, query) {
  const kind = query.get("kind") ?? "";
  const answers = await Promise.allSettled(DATABASES.map((db) => call(db, "qaf_trash", { p: { limit: 500 } })));
  const good = answers.filter((a) => a.value).map((a) => a.value);
  if (!good.length) throw answers[0].reason;
  const newest = (a, b) => (a.at < b.at ? 1 : -1);
  const rows = good.flatMap((g) => g.rows).sort(newest);
  const log = good.flatMap((g) => g.log).sort(newest).slice(0, 100);
  const total = good.reduce((n, g) => n + g.total, 0);
  const again = () => trashPage(main, query);
  const tab = (k, label, n) => h("a", { href: k ? `#/trash?kind=${k}` : "#/trash", class: k === kind ? "tab on" : "tab" }, `${label} (${n})`);
  const shown = rows.filter((r) => !kind || r.kind === kind);
  const title = (r) => (PAGE[r.kind] ? h("a", { href: PAGE[r.kind](r.ref), class: "code" }, r.code) : h("b", { class: "code" }, r.code));
  fill(main, h("h1", {}, "Thùng rác"), partial(answers.flatMap((a, i) => (a.value ? [] : [DATABASES[i].name]))),
    h("p", { class: "help" }, "Mục ở đây không hiện trong danh sách, việc cần làm, Dashboard và tệp xuất. Khôi phục thì mọi thứ trở lại như trước khi xóa. Hệ thống không tự xóa vĩnh viễn."),
    h("nav", { class: "tabs" }, tab("", "Tất cả", rows.length), Object.entries(KIND).filter(([k]) => k === kind || rows.some((r) => r.kind === k)).map(([k, label]) => tab(k, label, rows.filter((r) => r.kind === k).length))),
    total > rows.length ? h("p", { class: "note" }, `Đang hiện ${rows.length} mục mới xóa nhất trong ${total} mục.`) : null,
    shown.length ? table(["Loại", "Mã", "Tên", "Người xóa", "Thời gian", "Lý do", ""], shown.map((r) => h("tr", {}, h("td", {}, KIND[r.kind]), h("td", {}, title(r), r.status ? badge("", r.status) : null), h("td", {}, r.name ?? ""), h("td", {}, r.by), h("td", { class: "code" }, time(r.at)), h("td", {}, r.reason),
      h("td", {}, button("Khôi phục", () => restore(r.kind, r.ref, r.code, again), { class: "plain small" }))))) : h("p", { class: "empty" }, "Thùng rác trống."),
    h("details", {}, h("summary", {}, `Nhật ký xóa và khôi phục (${log.length} lần gần nhất)`), table(["Thời gian", "Người", "Việc", "Mục", "Lý do"], log.map((l) => h("tr", {}, h("td", { class: "code" }, time(l.at)), h("td", {}, l.by), h("td", {}, l.action === "TRASH" ? "Xóa" : "Khôi phục"),
      h("td", {}, l.record ? l.what : l.what.replace(/^\w+/, (k) => KIND[k] ?? k)), h("td", {}, l.reason ?? "—"))))));
}

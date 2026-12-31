import { call, DB01, healthAll, mustChange, signedIn, signIn, signOut, whenSignedOut, workCount, dbOf } from "./router.js";
import { forgetChoices, openCode, recordsPage, workPage } from "./lists.js";
import { datasetPage } from "./dataset_page.js";
import { historyPage, leaveRecord, openRecord, recordPage, restandardPage } from "./record.js";
import { accountsPage, passwordPage, systemPage } from "./admin.js";
import { checkPage } from "./check.js";
import { canDelete, setOwner, trashPage } from "./trash.js";
import { dashboardPage } from "./dashboard.js";
import { packsPage } from "./packs_page.js";
import { loadPage } from "./load_page.js";
import { leaveCatalog, linksPage, masterForm, masterList, masterPage } from "./catalog.js";
import { lineForm, resolvePage, samplingForm, samplingList, samplingPage, standardForm, standardList, standardPage, trialPage } from "./standards.js";
import { formEdit, formList, formLook, formNew, formPage, formTrial } from "./forms.js";
import { fieldForm, fieldList, fieldPage, structureForm, structureList, structurePage } from "./library.js";
import { $, button, fail, field, h, say } from "./ui.js";

const main = $("main");
let me = null;
let current = null; // đường dẫn đang hiển thị
let drawing = 0;
let going = false;

function loginPage(note) {
  me = null;
  current = null;
  $("top").hidden = true;
  const name = h("input", { type: "text", autocomplete: "username", required: true, autocapitalize: "none", spellcheck: "false" });
  const password = h("input", { type: "password", autocomplete: "current-password", required: true });
  const go = h("button", {}, "Đăng nhập");
  main.replaceChildren(h("form", { class: "narrow card", onsubmit: async (event) => {
    event.preventDefault();
    go.disabled = true;
    $("message").replaceChildren(); // bỏ lời báo sai mật khẩu của lần trước
    try {
      await signIn(name.value.trim(), password.value);
      password.value = "";
      await start();
    } catch (error) {
      fail(error);
    } finally {
      go.disabled = false;
    }
  } }, h("h1", {}, "QA-FORM"), note ? h("p", { class: "bad" }, note) : null, field("Tên đăng nhập *", name), field("Mật khẩu *", password), go, h("p", { class: "help" }, "Quên mật khẩu: nhờ người quản trị đặt mật khẩu tạm.")));
  name.focus();
}

const badge = h("span", { class: "count-badge" });
async function count() {
  const n = await workCount().catch(() => null);
  if (n !== null) badge.textContent = n ? String(n) : "";
}

// Người quản trị thấy ngay trên thanh menu khi một Database mất kết nối hoặc đã dùng từ 70%.
const alarm = h("a", { href: "#/system", class: "alarm" });
async function watch() {
  if (!me?.perms.includes("core.manage_accounts")) return;
  const states = await healthAll();
  alarm.textContent = states.map(({ db, health }) => (!health ? `${db.name} không trả lời` : health.used_pct >= 85 ? `${db.name} đã dùng ${health.used_pct}%, ngừng nhận phiếu mới` : health.used_pct >= 70 ? `${db.name} đã dùng ${health.used_pct}%, sắp đầy` : "")).filter(Boolean).join("; ");
}

function menu() {
  const item = (href, ...text) => h("a", { href }, ...text);
  const config = [["#/forms", "formcfg.view_form"], ["#/fields", "fieldlib.view_fielddefinition"], ["#/structures", "masterdata.view_masterschemaversion"]].find(([, perm]) => me.perms.includes(perm))?.[0];
  $("top").replaceChildren(h("nav", {}, me.perms.includes("iqc.view_iqcrecord") ? [item("#/work", "Công việc của tôi ", badge), item("#/records", "Phiếu kiểm tra"), item("#/dashboard", "Dashboard"), button("Mở theo mã", openCode, { class: "link" })] : null,
    me.perms.includes("masterdata.view_masteritem") ? item("#/master", "Danh mục") : null, me.perms.includes("standards.view_standardset") ? item("#/standards", "Tiêu chuẩn") : null, config ? item(config, "Biểu mẫu") : null, me.perms.includes("core.manage_accounts") ? item("#/accounts", "Tài khoản và quyền") : null, canDelete() ? item("#/trash", "Thùng rác") : null, ["core.backup_data", "iqc.export_archive", "iqc.import_archive"].some((p) => me.perms.includes(p)) ? item("#/packs", "Sao lưu và lưu trữ") : null, item("#/system", "Hai Database")),
  h("nav", {}, alarm, h("span", { title: me.roles.join(", ") }, me.name), item("#/password", "Đổi mật khẩu"), button("Đăng xuất", async () => {
    if (!(await leaveRecord() && await leaveCatalog())) return;
    await signOut();
    history.replaceState(null, "", location.pathname);
    loginPage();
  }, { class: "link" })));
  $("top").hidden = false;
}

async function start() {
  me = await call(DB01, "qaf_me");
  setOwner(me);
  forgetChoices();
  if (mustChange()) {
    $("top").hidden = true;
    return passwordPage(main, true);
  }
  menu();
  count();
  watch();
  current = null;
  await route();
}

async function route() {
  if (!me || going) return;
  if (mustChange()) return passwordPage(main, true);
  const hash = location.hash || "#/work";
  if (hash === current) return;
  if (current !== null) {
    going = true;
    try {
      if (!(await leaveRecord() && await leaveCatalog())) {
        history.replaceState(null, "", current); // người dùng ở lại phiếu
        return;
      }
    } finally {
      going = false;
    }
  }
  current = hash;
  const turn = ++drawing;
  const [path, query = ""] = hash.slice(2).split("?");
  const [page, id, part, sub] = path.split("/");
  const q = new URLSearchParams(query);
  document.body.classList.toggle("bare", q.get("bare") === "1"); // trong khung “Xem bố cục”: không có thanh trên
  const target = h("div"); // vẽ vào vùng riêng rồi mới đưa lên: trang mở chậm không đè lên trang mới
  const view = {
    work: () => workPage(target, q),
    records: () => recordsPage(target, q, me),
    dataset: () => datasetPage(target, q),
    dashboard: () => dashboardPage(target, q),
    trash: () => trashPage(target, q),
    packs: () => packsPage(target, me),
    record: () => ({ history: () => historyPage(target, id), restandard: () => restandardPage(target, id) })[part]?.() ?? recordPage(main, id),
    master: () => (!id ? masterList(target, q, me) : id === "new" ? masterForm(target, { type: part ?? "" }, q) : part === "edit" ? masterForm(target, { code: id }, q) : masterPage(target, id, me)),
    standards: () => {
      if (!id) return standardList(target, q);
      if (id === "resolve") return resolvePage(target, q);
      if (id === "new") return standardForm(target, q.get("copy") ? { copy: q.get("copy") } : {});
      const key = { edit: { id: Number(id) }, clone: { set: Number(q.get("set")), clone: id }, name: { name: Number(q.get("set")) } }[part];
      return key ? standardForm(target, key) : part === "line" ? lineForm(target, id, sub ?? "new") : part === "trial" ? trialPage(target, id) : standardPage(target, id);
    },
    sampling: () => (!id ? samplingList(target, q) : id === "new" ? samplingForm(target, {}) : part === "edit" ? samplingForm(target, { id: Number(id) }) : part === "clone" ? samplingForm(target, { set: Number(q.get("set")), clone: id }) : samplingPage(target, id)),
    links: () => linksPage(target, q, me),
    forms: () => {
      if (!id) return formList(target, q, me);
      if (id === "new") return formNew(target, q);
      if (part === "trial" && q.get("package")) return formTrial(main, id, q); // trang phiếu đọc ô đang có trên màn hình nên vẽ thẳng
      return ({ edit: () => formEdit(target, id), trial: () => formTrial(target, id, q), look: () => formLook(target, id, q) })[part]?.() ?? formPage(target, id, me);
    },
    fields: () => (!id ? fieldList(target, q, me) : id === "new" ? fieldForm(target) : part === "edit" ? fieldForm(target, id) : fieldPage(target, id, q, me)),
    structures: () => (!id ? structureList(target, q, me) : sub === "edit" ? structureForm(target, id, part) : structurePage(target, id, part, q, me)),
    accounts: () => accountsPage(target, me),
    system: () => systemPage(target, me),
    password: () => passwordPage(target, false),
    check: () => checkPage(target, me),
    load: () => loadPage(target),
  }[page];
  if (!view || (page === "record" && !/^\d+$/.test(id ?? ""))) {
    main.replaceChildren(h("p", {}, "Không có trang này."));
    return;
  }
  main.classList.add("busy");
  try {
    await view();
    if (turn === drawing && target.hasChildNodes()) main.replaceChildren(target);
  } catch (error) {
    if (turn === drawing && me) {
      main.replaceChildren(h("p", { class: "bad" }, error.message), button("Thử lại", async () => { current = null; await route(); }));
    }
  } finally {
    if (turn === drawing) main.classList.remove("busy");
  }
  for (const a of $("top").querySelectorAll("a")) a.classList.toggle("on", (page === "fields" || page === "structures" || page === "forms") && a.textContent === "Biểu mẫu" || a.getAttribute("href") === `#/${{ dataset: "records", sampling: "standards", links: "master", fields: "forms", structures: "forms" }[page] ?? page}`);
}

addEventListener("hashchange", () => route().catch(fail));
whenSignedOut((why) => {
  if (openRecord()?.dirty()) say("Phiên đăng nhập đã hết. Phần chưa lưu không gửi được.", true);
  loginPage(why);
});

let beats = 0;
setInterval(async () => {
  if (!me || document.visibilityState !== "visible" || !signedIn()) return;
  count();
  if (++beats % 5 === 0) watch();
  const record = openRecord();
  if (!record) return;
  const state = await call(dbOf(record.id), "qaf_my_count", { p_record: record.id }).catch(() => null);
  if (state && openRecord() === record) record.changedTo(state.row_version, state.status);
}, 60000);

if (signedIn()) start().catch((error) => { loginPage(error.message); });
else loginPage();

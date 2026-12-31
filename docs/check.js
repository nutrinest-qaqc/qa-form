// Kiểm tra tự động trên hai Database thật, chỉ với dữ liệu giả. Chỉ người quản lý tài khoản chạy được, và chỉ khi Database còn ở giai đoạn thử.
// Tạo sáu tài khoản thử với mật khẩu ngẫu nhiên không hiện ra và không lưu; chạy xong thì khóa cả sáu.
import { DATABASES } from "./config.js";
import { loadFake, randomPassword } from "./admin.js";
import { ApiError, askToken, call, DB01, DB02, findRecord, healthAll, myWork, nudge, order, RecordList, rpc, send, setPassword } from "./router.js";
import { ask, fill, button, h, table, time } from "./ui.js";
import { loadFonts, makeList, recordPdf, recordXlsx } from "./export.js";
import { fileName, makeDataset } from "./dataset.js";
import { COLUMNS } from "./columns.js";
import { merge } from "./dashboard.js";
import { newKey, readKey, readPack, shaText } from "./pack.js";
import { checkRestore, importArchive, makeArchive, makeBackup, mergeArchives, openBackup, previewArchive, sendBy } from "./lifecycle.js";

export const TEAM = {
  "thu.kt1": ["Người kiểm tra thử 1", ["QAF_INSPECTOR"], ["ENTRY"]], "thu.kt2": ["Người kiểm tra thử 2", ["QAF_INSPECTOR"], ["ENTRY"]], "thu.gs1": ["Người giám sát thử", ["QAF_SUPERVISOR"], ["CHECK"]],
  "thu.pd1": ["Người phê duyệt thử", ["QAF_APPROVER"], ["APPROVE"]], "thu.ql1": ["Người mở lại thử", ["QAF_QA_MANAGER", "QAF_FIELD_ADMIN", "QAF_SCHEMA_ADMIN"], ["REOPEN"]],
  "thu.tc1": ["Người soạn thử", ["QAF_STANDARD_AUTHOR", "QAF_FIELD_ADMIN", "QAF_FIELD_AUTHOR", "QAF_SCHEMA_ADMIN", "QAF_FORM_AUTHOR", "QAF_FORM_RELEASER", "QAF_ARCHIVE"], []],
};
const OBJECT = "MAT-900001";
const FORM = "QC-BM-05";

// Tạo hoặc mở khóa một tài khoản thử với mật khẩu ngẫu nhiên rồi đăng nhập bằng tài khoản đó.
export async function openAccount(username, accounts, factory, must = (_, promise) => promise) {
  const [display_name, groups, duties] = TEAM[username], old = accounts.find((a) => a.username === username), password = randomPassword();
  const saved = await must(`Tạo và phân quyền ${username}`, call(DB01, "qaf_account_save", { p: { ...(old ? { id: old.id } : { username }), display_name, job_title: "Tài khoản thử FAKE", active: true, uat_only: false, groups, factories: Object.fromEntries(duties.map((d) => [d, [factory.code]])) } }));
  await must(`Đặt mật khẩu tạm cho ${username}`, setPassword(username, password));
  const answer = await must(`${username} đăng nhập được`, askToken(username, password));
  return { id: saved.id, password, display_name, groups, factories: saved.factories, token: answer.access_token, answer };
}
export const lockAccount = (p) => call(DB01, "qaf_account_save", { p: { id: p.id, display_name: p.display_name, job_title: "Tài khoản thử FAKE", active: false, uat_only: false, groups: p.groups, factories: p.factories } });

export async function checkPage(main, me) {
  const body = h("tbody");
  const summary = h("p", { class: "count" });
  const report = h("pre", { hidden: true });
  const file = h("input", { type: "file", accept: "application/json" });
  const results = [];
  const note = (name, good, detail = "") => {
    results.push([good, name, detail]);
    body.append(h("tr", {}, h("td", {}, name), h("td", { class: good ? "good" : "bad" }, good ? "ĐẠT" : "KHÔNG ĐẠT"), h("td", {}, detail)));
    summary.textContent = `${results.filter(([g]) => g).length}/${results.length} mục đạt`;
    if (!good && results.filter(([g]) => !g).length > 25) throw new Error("Quá nhiều mục không đạt, dừng lại.");
  };
  const outcome = (promise) => promise.then((value) => ({ value }), (error) => { if (error instanceof ApiError) return { error }; throw error; });
  const refused = async (name, promise, codes) => {
    const { error } = await outcome(promise);
    note(name, Boolean(error && codes.includes(error.code)), error ? error.message : "Không bị từ chối");
  };
  const must = async (name, promise) => {
    const { value, error } = await outcome(promise);
    note(name, !error, error?.message ?? "");
    if (error) throw new Error(`Dừng ở “${name}”: ${error.message}`);
    return value;
  };

  async function setUp() {
    let states = await healthAll();
    for (const { db, health, error } of states) note(`Đăng nhập thật, ${db.name} nhận ra người dùng`, Boolean(health), error?.message ?? `dung lượng ${health.used_mb} MB`);
    if (states.some((s) => !s.health)) throw new Error("Chưa đọc được đủ hai Database.");
    if (states.some((s) => s.health.stage !== "TEST")) throw new Error("Database không còn ở giai đoạn thử nên không chạy kiểm tra.");
    if (!states[1].health.core_paired) {
      const first = await must("Ghép đôi DB02 với DB01", call(DB02, "qaf_sync_start", { p_peer_key: DATABASES[0].key }));
      note("Chép danh mục lần đầu", first.ready && !first.error, first.error ?? "");
    }
    if (file.files[0]) {
      const start = performance.now();
      await must("Nạp dữ liệu giả vào DB01 (có tiêu chuẩn QC-BM-05)", loadFake(file.files[0]));
      note("Thời gian nạp và chuyển sang DB02", true, `${((performance.now() - start) / 1000).toFixed(1)} giây`);
    }
    const state = await must("Gọi DB02 lấy danh mục", call(DB02, "qaf_sync_now", {}));
    note("DB02 lấy được danh mục từ DB01 qua mạng", state.ready && !state.error, state.error ?? `phiên bản ${state.no}`);
    const cmp = await must("Gọi DB02 so sánh toàn bộ danh mục", call(DB02, "qaf_sync_now", { p_mode: "COMPARE" }));
    note("Hai bên giống nhau từng bảng", cmp.ready && !cmp.error, cmp.error ?? "");
    states = await healthAll();
    note("Cả hai Database sẵn sàng nhận phiếu mới", order(states).length === 2, states.map((s) => `${s.db.name}: bản ${s.health?.core_no}`).join(", "));
  }

  async function team() {
    const { accounts, factories } = await call(DB01, "qaf_accounts");
    const factory = factories.find((f) => f.status === "ACTIVE");
    if (!factory) throw new Error("Chưa có nhà máy trong danh mục. Hãy chọn tệp dữ liệu giả rồi chạy lại.");
    const people = {};
    for (const username of Object.keys(TEAM)) {
      const { answer, ...person } = await openAccount(username, accounts, factory, must);
      people[username] = person;
      if (username === "thu.kt1") note("Mật khẩu tạm buộc đổi ở lần đăng nhập đầu", answer.user?.user_metadata?.must_change === true);
    }
    note("Tài khoản vừa tạo có ngay ở DB02", await nudge());
    return people;
  }

  async function passwords(people) {
    const p = people["thu.kt1"];
    const next = randomPassword();
    const change = (current_password, password, token) => send(`${DB01.url}/auth/v1/user`, { method: "PUT", headers: { apikey: DB01.key, Authorization: `Bearer ${token}`, "Content-Type": "application/json" }, body: JSON.stringify({ password, current_password, data: { must_change: false } }) });
    await must("Người dùng tự đổi mật khẩu", change(p.password, next, p.token));
    const old = await outcome(askToken("thu.kt1", p.password));
    note("Mật khẩu cũ hết tác dụng", old.error?.status === 400, old.error?.message ?? "Vẫn vào được");
    const again = await must("Mật khẩu mới đăng nhập được", askToken("thu.kt1", next));
    note("Không còn bị buộc đổi mật khẩu", !again.user?.user_metadata?.must_change);
    p.password = next;
    p.token = again.access_token;
    const byOther = await outcome(send(`${DB01.url}/functions/v1/accounts`, { method: "POST", headers: { apikey: DB01.key, Authorization: `Bearer ${p.token}`, "Content-Type": "application/json" }, body: JSON.stringify({ username: "thu.kt2", password: randomPassword() }) }, 30000));
    note("Người kiểm tra không đặt được mật khẩu của người khác", byOther.error?.status === 403 || byOther.error?.code === "NOT_ALLOWED", byOther.error?.message ?? "Không bị từ chối");
    for (const db of DATABASES) {
      await refused(`${db.name}: người kiểm tra không xem được danh sách tài khoản`, rpc(db, p.token, "qaf_accounts"), ["NOT_ALLOWED"]);
      const guest = await outcome(rpc(db, null, "qaf_records", { p: {} }));
      note(`${db.name}: khách chưa đăng nhập bị từ chối`, [401, 403].includes(guest.error?.status), guest.error?.message ?? "Không bị từ chối");
    }
    await refused("DB02 không cho sửa tài khoản tại chỗ", call(DB02, "qaf_account_save", { p: { id: p.id, display_name: "x", groups: [], factories: {} } }), ["CORE_READ_ONLY"]);
  }

  // Danh mục: thêm, sửa, liên kết ở DB01, có ngay ở DB02. Mục thử tên có chữ FAKE và được chuyển “Ngừng hẳn” ở cuối.
  async function catalog(people) {
    const T = (name) => `Danh mục: ${name}`;
    const save = (p) => call(DB01, "qaf_master_save", { p });
    const mark = Date.now();
    const form = await must(T("mở màn hình thêm bao bì"), call(DB01, "qaf_master_form", { p: { type: "PKG" } }));
    const group = form.groups[0]?.[0];
    if (!group) { note(T("có nhóm bao bì để thử"), false, "Hãy chọn tệp dữ liệu giả rồi chạy lại."); return; }
    const shape = await must(T("lấy cấu trúc của nhóm"), call(DB01, "qaf_master_form", { p: { type: "PKG", group } }));
    const base = { type: "PKG", group, schema: shape.schema, status: "ACTIVE", values: Object.fromEntries(shape.fields.map((f) => [f.key, f.options?.[0]?.[0] ?? "1"])) };
    const name = `Bao bì thử tự động FAKE ${mark}`;
    const pair = await Promise.all([outcome(save({ ...base, name })), outcome(save({ ...base, name: name.toUpperCase() }))]);
    const made = pair.find((r) => r.value)?.value;
    note(T("hai người thêm cùng tên cùng lúc: chỉ một mục được tạo"), Boolean(made) && pair.filter((r) => r.error?.code === "FIELDS").length === 1, pair.map((r) => r.value?.code ?? JSON.stringify(r.error?.details ?? r.error?.message)).join("; "));
    if (!made) return;
    await refused(T("thiếu tên và sai ngày bị từ chối"), save({ ...base, name: " ", valid_from: "31/02/2026" }), ["FIELDS"]);
    note(T("DB02 có ngay mục mới"), await nudge() && (await outcome(call(DB02, "qaf_master_item", { p_code: made.code }))).value?.name === (await call(DB01, "qaf_master_item", { p_code: made.code })).name, made.code);
    await refused(T("DB02 không cho sửa tại chỗ"), call(DB02, "qaf_master_save", { p: { ...base, name: `${name} DB02` } }), ["CORE_READ_ONLY"]);
    const inspector = people["thu.kt1"].token;
    await refused(T("người kiểm tra không thêm được"), rpc(DB01, inspector, "qaf_master_save", { p: { ...base, name: `${name} KT` } }), ["NOT_ALLOWED"]);
    note(T("người kiểm tra xem được"), Boolean((await outcome(rpc(DB01, inspector, "qaf_master_item", { p_code: made.code }))).value));
    const guest = await outcome(rpc(DB01, null, "qaf_master_list", { p: {} }));
    note(T("khách chưa đăng nhập bị từ chối"), [401, 403].includes(guest.error?.status), guest.error?.message ?? "Không bị từ chối");
    const change = (row_version, more) => save({ ...base, type: undefined, code: made.code, name, row_version, ...more });
    const two = await Promise.all([1, 2].map((n) => outcome(change(1, { note: `Bên ${n}` }))));
    note(T("hai người sửa cùng lúc: một bên lưu, bên kia được báo"), two.filter((r) => r.value).length === 1 && two.filter((r) => r.error?.code === "CHANGED").length === 1, two.map((r) => r.value ? "đã lưu" : r.error.message).join("; "));
    const { orgs } = await call(DB01, "qaf_master_item", { p_code: made.code });
    const org = orgs.SUPPLIER[0]?.[0];
    if (org) {
      const link = await must(T("thêm liên kết nhà cung cấp"), call(DB01, "qaf_link_add", { p: { item: made.code, org, side: "SUPPLIER" } }));
      await refused(T("không tạo liên kết trùng"), call(DB01, "qaf_link_add", { p: { item: made.code, org, side: "SUPPLIER" } }), ["REFUSED"]);
      const ended = await must(T("kết thúc liên kết"), call(DB01, "qaf_link_end", { p_id: link.id }));
      note(T("liên kết còn trong lịch sử, có ngày kết thúc"), ended.id === link.id && Boolean(ended.to));
    } else note(T("có nhà cung cấp để thử liên kết"), false);
    await must(T("ngừng hẳn mục thử"), change(2, { status: "RETIRED" }));
    const last = await call(DB01, "qaf_master_item", { p_code: made.code });
    note(T("lịch sử ghi đủ: tạo, sửa, ngừng"), last.history.length === 3 && last.history[0].changes.some(([, , b]) => b === "Ngừng hẳn"), `${last.history.length} dòng`);
    const both = await nudge();
    const copy = await outcome(call(DB02, "qaf_master_item", { p_code: made.code }));
    note(T("hai Database giống nhau sau các thay đổi"), both && JSON.stringify(copy.value?.links) === JSON.stringify(last.links) && copy.value?.status === "RETIRED");
  }

  // Tiêu chuẩn và lấy mẫu: soạn, gửi duyệt, phát hành, phiên bản mới, thu hồi. Chỉ dùng một bao bì giả riêng nên không đụng tiêu chuẩn đang có.
  async function standards(people) {
    const T = (name) => `Tiêu chuẩn: ${name}`;
    const as = (who, fn, p, db = DB01) => rpc(db, people[who].token, fn, fn === "qaf_standard" || fn === "qaf_sampling" ? { p_id: p } : { p });
    const [author, boss] = ["thu.tc1", "thu.ql1"];
    const mark = Date.now();
    const iso = (days) => new Date(mark + 7 * 3600000 + days * 86400000).toISOString().slice(0, 10);
    const step = async (kind, id, action, who, more = {}) => as(who, `qaf_${kind}_action`, { id, action, row_version: (await as(who, `qaf_${kind}`, id)).row_version, ...more });

    const info = { version_label: "V1", valid_from: iso(0), source_reference: "Dữ liệu giả của phép thử tự động, không phải tiêu chuẩn thật" };
    const set = await must(T("tạo bộ bảng AQL giả"), as(author, "qaf_sampling_save", { ...info, name: `Bộ bảng thử tự động FAKE ${mark}`, inspection_mode: "NORMAL" }));
    const tables = async (op, data) => as(author, "qaf_sampling_tables", { id: set.id, op, data, row_version: (await as(author, "qaf_sampling", set.id)).row_version });
    await must(T("nhập Bảng 1"), tables("add_letters", "A 2\nB 3\nC 5"));
    await must(T("nhập mức AQL"), tables("add_levels", "1"));
    await refused(T("bảng còn ô trống thì không gửi duyệt được"), step("sampling", set.id, "submit", author), ["REFUSED"]);
    const cells = (await as(author, "qaf_sampling", set.id)).cells.map(([x]) => x.id);
    await must(T("nhập Bảng 2, có ô chuyển mã"), tables("cells", Object.fromEntries(cells.map((id, i) => [id, ["0/1", "→C", "0/1"][i]]))));
    await must(T("gửi duyệt bộ bảng"), step("sampling", set.id, "submit", author));
    await refused(T("người soạn không tự duyệt được"), step("sampling", set.id, "approve", author), ["NOT_ALLOWED"]);
    await must(T("người khác phát hành bộ bảng"), step("sampling", set.id, "approve", boss));
    await refused(T("bộ bảng đã phát hành không sửa được"), tables("add_letters", "D 8"), ["STALE"]);

    const { groups } = await call(DB01, "qaf_master_form", { p: { type: "PKG" } });
    const shape = await call(DB01, "qaf_master_form", { p: { type: "PKG", group: groups[0][0] } });
    const item = { group: groups[0][0], schema: shape.schema, values: Object.fromEntries(shape.fields.map((f) => [f.key, f.options?.[0]?.[0] ?? "1"])), name: `Bao bì thử tiêu chuẩn FAKE ${mark}` };
    const object = await must(T("thêm bao bì giả để áp dụng"), call(DB01, "qaf_master_save", { p: { ...item, type: "PKG", status: "ACTIVE" } }));
    const values = { ...info, name: `Tiêu chuẩn thử tự động FAKE ${mark}`, group: "STD02", object: object.code, nsx_rule: "REQUIRED", mfr_lot_rule: "OPTIONAL" };
    await refused(T("người kiểm tra không soạn được"), as("thu.kt1", "qaf_standard_save", { values }), ["NOT_ALLOWED"]);
    await refused(T("thiếu nguồn và sai ngày bị từ chối"), as(author, "qaf_standard_save", { values: { ...values, source_reference: "", valid_from: "31/02/2027" } }), ["FIELDS"]);
    const made = await must(T("tạo bộ tiêu chuẩn"), as(author, "qaf_standard_save", { values }));
    const form = await must(T("mở màn hình chỉ tiêu"), as(author, "qaf_standard_line_form", { id: made.id }));
    const [first, second] = form.indicators.map(([c]) => c);
    const unit = form.units[0][0];
    const line = (row_version, more) => as(author, "qaf_standard_line_save", { id: made.id, row_version, values: { indicator: first, condition_type: "RANGE_MINMAX", uom: unit, limit_min: "1,5", limit_max: "2.5", display_decimals: "1", sampling: "SM02", aql_set: String(set.id), code_letter: "B", aql: "1", sample_uom: unit, required_for_approval: true, ...more } });
    await refused(T("giới hạn dưới lớn hơn giới hạn trên bị từ chối"), line(form.row_version, { limit_min: "9" }), ["REFUSED"]);
    const pair = await Promise.all([outcome(line(form.row_version, {})), outcome(line(form.row_version, { indicator: second }))]);
    note(T("hai cửa sổ lưu cùng lúc: một bên lưu, bên kia được báo"), pair.filter((x) => x.value).length === 1 && pair.filter((x) => x.error?.code === "CHANGED").length === 1, pair.map((x) => x.value ? "đã lưu" : x.error.message).join("; "));
    let v = await as(author, "qaf_standard", made.id);
    await must(T("thêm chỉ tiêu định tính, lấy mẫu cố định"), line(v.row_version, { indicator: v.lines[0].code === first ? second : first, condition_type: "QUALITATIVE", criterion_text: "Không rách FAKE", sampling: "SM01", fixed_n: "2", accept_rule: "ALL" }));
    v = await as(author, "qaf_standard", made.id);
    note(T("số mẫu, Ac, Re do hệ thống tra, mã B chuyển sang C"), v.lines[0].sampling.includes("5") && v.lines.length === 2, v.lines.map((l) => `${l.limits}: ${l.sampling}`).join("; "));
    await must(T("gửi duyệt"), step("standard", made.id, "submit", author));
    await refused(T("người soạn không tự phát hành được"), step("standard", made.id, "approve", author), ["NOT_ALLOWED"]);
    await must(T("trả lại có lý do"), step("standard", made.id, "return", boss, { reason: "Thử trả lại" }));
    await must(T("gửi duyệt lần hai"), step("standard", made.id, "submit", author));
    await must(T("người khác phát hành"), step("standard", made.id, "approve", boss));
    await refused(T("tiêu chuẩn đã phát hành không sửa được"), line(undefined, {}), ["STALE"]);
    const numeric = v.lines.find((l) => l.result === "NUMERIC");
    const trial = await must(T("thử đánh giá"), as(author, "qaf_standard_trial", { id: made.id, values: Object.fromEntries(v.lines.map((l) => [l.id, l === numeric ? "1,5; 2; 2; 2; 2,6" : ["2", "", ""]])) }));
    note(T("một mẫu vượt giới hạn: không đạt; giá trị đúng giới hạn: đạt"), trial.rows.find((x) => x.line === numeric.id).result === "FAIL" && trial.rows.find((x) => x.line === numeric.id).cells[0][1] === "PASS" && trial.rows.find((x) => x.line !== numeric.id).result === "PASS", trial.note);

    note(T("DB02 nhận bản vừa phát hành"), await nudge());
    const chosen = await must(T("DB02 tự chọn đúng tiêu chuẩn"), as(author, "qaf_standard_resolve", { object: object.code, on: iso(0) }, DB02));
    note(T("DB02 chọn đúng phiên bản"), chosen.state === "OK" && chosen.version.id === made.id, chosen.state);
    await refused(T("DB02 không cho sửa tại chỗ"), as(author, "qaf_standard_save", { values }, DB02), ["CORE_READ_ONLY"]);
    for (const fn of ["qaf_standards", "qaf_sampling_list"]) { const guest = await outcome(rpc(DB01, null, fn, { p: {} })); note(T(`khách chưa đăng nhập bị từ chối (${fn})`), [401, 403].includes(guest.error?.status), guest.error?.message ?? "Không bị từ chối"); }

    const next = await must(T("tạo phiên bản 2 từ phiên bản 1"), as(author, "qaf_standard_save", { set: v.set, clone: String(made.id), values: { ...info, version_label: "V2", valid_from: iso(1) } }));
    await must(T("gửi duyệt phiên bản 2"), step("standard", next.id, "submit", author));
    await refused(T("phát hành phiên bản 2 phải đồng ý kết thúc phiên bản 1"), step("standard", next.id, "approve", boss), ["REFUSED"]);
    await must(T("phát hành phiên bản 2"), step("standard", next.id, "approve", boss, { end_previous: true }));
    const old = await as(boss, "qaf_standard", made.id);
    note(T("phiên bản 1 kết thúc đúng ngày, nội dung giữ nguyên"), old.to === iso(0) && JSON.stringify(old.lines.map((l) => [l.limits, l.sampling])) === JSON.stringify(v.lines.map((l) => [l.limits, l.sampling])), `đến ${old.to}`);
    await refused(T("bộ bảng đang được dùng thì không thu hồi được"), step("sampling", set.id, "withdraw", boss, { reason: "Dọn sau khi thử" }), ["REFUSED"]);
    for (const id of [next.id, made.id]) await must(T(`thu hồi ${id === made.id ? "phiên bản 1" : "phiên bản 2"}`), step("standard", id, "withdraw", boss, { reason: "Dọn sau khi thử" }));
    await must(T("thu hồi bộ bảng"), step("sampling", set.id, "withdraw", boss, { reason: "Dọn sau khi thử" }));
    await must(T("ngừng hẳn bao bì thử"), call(DB01, "qaf_master_save", { p: { ...item, code: object.code, row_version: 1, status: "RETIRED" } }));
    const both = await nudge();
    const [one, two] = await Promise.all([DB01, DB02].map((db) => as(boss, "qaf_standard", made.id, db)));
    note(T("hai Database giống nhau sau các thay đổi"), both && one.status === "SUPERSEDED" && JSON.stringify([one.lines, one.scopes, one.versions, one.snapshot]) === JSON.stringify([two.lines, two.scopes, two.versions, two.snapshot]), one.label);
    note(T("lịch sử ghi lý do thu hồi và trả lại"), one.history.filter((x) => x.after?.reason).length === 2, `${one.history.length} dòng`);
  }

  // Trường, cấu trúc danh mục, biểu mẫu: soạn, người khác phát hành, nhập thử, lập phiếu, phiên bản 2, ngừng dùng. Dùng nhóm bao bì và biểu mẫu giả riêng nên không đụng cấu hình đang có.
  async function forms(people) {
    const T = (name) => `Biểu mẫu: ${name}`;
    const as = (who, fn, p, db = DB01) => rpc(db, people[who].token, fn, { p });
    const [author, boss] = ["thu.tc1", "thu.ql1"];
    const mark = Date.now();
    const why = "Dọn sau khi thử";
    const plain = (t) => `${t} FAKE ${mark}`;

    // trường
    const values = { data_type: "enum", label: plain("Trường thử tự động"), group_name: "Thử FAKE", widget: "buttons", options: [{ code: "A", label: "Loại A", active: true }, { code: "B", label: "Loại B", active: true }] };
    await refused(T("người kiểm tra không khai báo được trường"), as("thu.kt1", "qaf_field_save", { values }), ["NOT_ALLOWED"]);
    await refused(T("trường thiếu tên và lựa chọn bị từ chối"), as(author, "qaf_field_save", { values: { ...values, label: "", options: [] } }), ["FIELDS"]);
    const { key } = await must(T("khai báo trường"), as(author, "qaf_field_save", { values }));
    const fieldStep = async (action, who, more = {}) => as(who, "qaf_field_action", { key, action, row_version: (await as(who, "qaf_field", { key })).work?.row_version, ...more });
    await must(T("gửi kiểm tra trường"), fieldStep("submit", author));
    await refused(T("người soạn trường không tự kiểm tra được"), fieldStep("check", author), ["NOT_ALLOWED"]);
    await must(T("người khác kiểm tra trường"), fieldStep("check", boss));
    await must(T("người khác phát hành trường"), fieldStep("release", boss));
    await refused(T("trường đã phát hành không sửa được"), as(author, "qaf_field_save", { key, row_version: 1, values }), ["STALE"]);

    // cấu trúc riêng của một nhóm bao bì giả
    const groupForm = await call(DB01, "qaf_master_form", { p: { type: "BGR" } });
    const group = await must(T("thêm nhóm bao bì giả"), call(DB01, "qaf_master_save", { p: { type: "BGR", name: plain("Nhóm bao bì thử tự động"), status: "ACTIVE", schema: groupForm.schema, values: Object.fromEntries(groupForm.fields.map((f) => [f.key, f.options?.[0]?.[0] ?? "1"])) } }));
    const place = { type: "PKG", scope: group.code };
    const treeStep = async (action, who) => as(who, "qaf_structure_action", { ...place, action, row_version: (await as(who, "qaf_structure", place)).work?.row_version });
    const treeSave = async (rows) => as(author, "qaf_structure_save", { ...place, rows, note: "Thử tự động", row_version: (await as(author, "qaf_structure_form", place)).row_version });
    const release = async (what) => {
      await must(T(`gửi kiểm tra ${what}`), treeStep("submit", author));
      await must(T(`kiểm tra ${what}`), treeStep("check", boss));
      await must(T(`phát hành ${what}`), treeStep("release", boss));
    };
    await must(T("tạo cấu trúc của nhóm"), treeStep("new", author));
    await must(T("chọn trường cho cấu trúc"), treeSave([{ key, label: "", required: true, readonly: false, default: "", widget: "buttons" }]));
    await release("cấu trúc");
    const shape = await must(T("màn hình thêm bao bì có trường mới"), call(DB01, "qaf_master_form", { p: { type: "PKG", group: group.code } }));
    note(T("trường mới bắt buộc, hiện bằng nút chọn"), shape.fields.length === 1 && shape.fields[0].key === key && shape.fields[0].required && shape.fields[0].widget === "buttons");
    const item = { type: "PKG", group: group.code, schema: shape.schema, status: "ACTIVE", name: plain("Bao bì thử biểu mẫu") };
    await refused(T("thiếu trường bắt buộc thì không lưu"), call(DB01, "qaf_master_save", { p: { ...item, values: { [key]: "" } } }), ["FIELDS"]);
    const made = await must(T("lưu bao bì có giá trị của trường mới"), call(DB01, "qaf_master_save", { p: { ...item, values: { [key]: "A" } } }));

    // biểu mẫu
    const code = `THU-${mark}`;
    const form = await must(T("tạo biểu mẫu"), as(author, "qaf_form_create", { code, title: plain("Biểu mẫu thử tự động"), object_type: "PKG", description: "" }));
    await refused(T("không tạo trùng mã"), as(author, "qaf_form_create", { code, title: "x", object_type: "PKG" }), ["FIELDS"]);
    const draft = async (id) => as(author, "qaf_form_form", { id });
    const layoutOf = (v, change = () => {}) => {
      const l = { info: v.layout.info, view: v.layout.view ?? {}, indicator_source: v.layout.indicator_source, indicators: (v.layout.indicators ?? []).map((i) => i.par), conditions: Object.fromEntries(v.names.condition.map(([k], n) => [k, (v.layout.conditions ?? []).find((c) => c.code === k)?.par ?? v.pars[n][0]])),
        groups: v.layout.groups.map((g) => ({ ...g, items: g.items.map((i) => ({ ...i, label: i.label ?? "", default: i.default ?? "", widget: i.widget ?? "", range: { min: i.range?.min ?? "", max: i.range?.max ?? "" } })) })) };
      change(l);
      return l;
    };
    const save = (v, id, change) => as(author, "qaf_form_save", { id, row_version: v.row_version, note: "Thử tự động", layout: layoutOf(v, change) });
    const extra = { kind: "field", key, label: "", required: false, readonly: false, default: "", widget: "buttons", range: { min: "", max: "" }, view: { w: "L" } };
    let v = await draft(form.id);
    const half = await must(T("lưu bản nháp còn thiếu tên nhóm"), save(v, form.id, (l) => { l.groups[0].items.push(extra); l.groups[1].title = ""; }));
    note(T("bản nháp thiếu được giữ và báo rõ chỗ thiếu"), !half.ready && Boolean(half.errors[v.layout.groups[1].key]), Object.values(half.errors).join(" "));
    await refused(T("biểu mẫu còn thiếu thì không gửi được"), as(author, "qaf_form_action", { id: form.id, action: "review", row_version: half.row_version }), ["REFUSED"]);
    v = await draft(form.id);
    const pair = await Promise.all(["Một", "Hai"].map((t) => outcome(save(v, form.id, (l) => { l.groups[1].title = `Thông tin lô ${t}`; }))));
    note(T("hai cửa sổ lưu cùng lúc: một bên lưu, bên kia được báo"), pair.filter((x) => x.value).length === 1 && pair.filter((x) => x.error?.code === "CHANGED").length === 1, pair.map((x) => x.value ? "đã lưu" : x.error.message).join("; "));

    const count = () => Promise.all(DATABASES.map(async (db) => JSON.stringify(await call(db, "qaf_records", { p: {} }))));
    const before = await count();
    const start = await must(T("mở nhập thử"), as(author, "qaf_form_trial", { id: form.id }));
    const at = { factory: start.factories[0][0], package: start.pick };
    const blank = await must(T("nạp tiêu chuẩn cho nhập thử"), as(author, "qaf_form_trial", { id: form.id, fields: at }));
    const samples = Object.fromEntries(blank.samples.map((i) => [i.id, Object.fromEntries(i.cells.map(([no]) => [no, i.type === "NUMERIC" ? middle(i.limits) : "PASS"]))]));
    const tried = await must(T("nhập thử đủ mẫu"), as(author, "qaf_form_trial", { id: form.id, fields: at, extra: { [key]: "B" }, samples }));
    const cell = (page) => page.groups.flatMap((g) => g.cells ?? []).find((c) => c.key === key);
    note(T("nhập thử tính kết quả và nhận trường mới"), tried.errors.length === 0 && tried.wrong.length === 0 && cell(tried)?.value === "B" && tried.samples.length > 0, `${tried.samples.length} chỉ tiêu; ${tried.std?.label ?? tried.std_state}`);
    note(T("nhập thử không tạo phiếu nào"), JSON.stringify(await count()) === JSON.stringify(before));

    const formStep = async (id, action, who, more = {}) => as(who, "qaf_form_action", { id, action, row_version: (await as(who, "qaf_form", { id })).row_version, ...more });
    await must(T("gửi chờ phát hành"), formStep(form.id, "review", author));
    await refused(T("người soạn không tự phát hành được"), formStep(form.id, "release", author), ["NOT_ALLOWED"]);
    await must(T("người khác phát hành"), formStep(form.id, "release", boss));
    await refused(T("biểu mẫu đã phát hành không sửa được"), as(author, "qaf_form_save", { id: form.id, row_version: 1, note: "", layout: layoutOf(v) }), ["STALE"]);
    note(T("DB02 nhận trường, cấu trúc và biểu mẫu"), await nudge());
    // lịch sử sửa cấu hình chỉ ghi ở DB01, nơi duy nhất được sửa
    const same = async (fn, p) => { const [a, b] = await Promise.all([DB01, DB02].map(async (db) => JSON.stringify({ ...await as(boss, fn, p, db), history: null }))); return a === b; };
    note(T("hai Database đọc giống nhau"), (await same("qaf_form", { id: form.id })) && (await same("qaf_field", { key })) && (await same("qaf_structure", place)));
    await refused(T("DB02 không cho sửa tại chỗ"), as(author, "qaf_form_create", { code: `${code}-2`, title: "x", object_type: "PKG" }, DB02), ["CORE_READ_ONLY"]);
    for (const fn of ["qaf_forms", "qaf_fields", "qaf_structures", "qaf_form_trial"]) { const guest = await outcome(rpc(DB01, null, fn, { p: {} })); note(T(`khách chưa đăng nhập bị từ chối (${fn})`), [401, 403].includes(guest.error?.status), guest.error?.message ?? "Không bị từ chối"); }

    // phiếu thật lập bằng biểu mẫu mới, ở mỗi Database một phiếu; xong thì hủy
    const token = people["thu.kt1"].token;
    const records = [];
    for (const db of DATABASES) {
      const { entry_factories } = await rpc(db, token, "qaf_choices");
      const r = await must(T(`${db.name}: lập phiếu bằng biểu mẫu mới`), rpc(db, token, "qaf_record_create", { p: { form: code, factory: String(entry_factories[0]), package: start.pick, request: crypto.randomUUID() } }));
      await must(T(`${db.name}: lưu giá trị của trường mới`), rpc(db, token, "qaf_record_save", { p_id: r.id, p: { row_version: r.row_version, save_id: crypto.randomUUID(), session: "check", extra: { [key]: "B" } } }));
      records.push([db, r.id]);
    }
    const next = await must(T("tạo phiên bản 2"), as(author, "qaf_form_action", { id: form.id, action: "new" }));
    await must(T("phiên bản 2 bỏ trường thử"), save(await draft(next.id), next.id, (l) => l.groups.forEach((g) => { g.items = g.items.filter((i) => i.key !== key); })));
    const diff = (await as(author, "qaf_form", { id: next.id })).diff;
    note(T("phiên bản 2 chỉ ra chỗ khác phiên bản 1"), diff.version === "V1" && diff.lines.some((t) => t.startsWith("Bỏ trường")), diff.lines.join("; "));
    await must(T("gửi phiên bản 2"), formStep(next.id, "review", author));
    await must(T("phát hành phiên bản 2"), formStep(next.id, "release", boss));
    await nudge();
    for (const [db, id] of records) {
      const page = await rpc(db, token, "qaf_record", { p_id: id });
      note(T(`${db.name}: phiếu đã lập giữ nguyên phiên bản 1 và giá trị`), page.form.version === "V1" && cell(page)?.value === "B", `${page.record}, biểu mẫu ${page.form.version}`);
      await must(T(`${db.name}: hủy phiếu thử`), rpc(db, token, "qaf_record_step", { p_id: id, p_step: "CANCEL", p: { seen: String(page.row_version), reason: why } }));
    }

    // dọn: ngừng dùng, không xóa
    await refused(T("trường đang dùng trong cấu trúc thì không ngừng được"), fieldStep("retire", boss, { reason: why }), ["REFUSED"]);
    await must(T("ngừng sử dụng biểu mẫu thử"), formStep(next.id, "retire", boss, { reason: why }));
    await must(T("tạo cấu trúc phiên bản 2"), treeStep("new", author));
    const other = (await as(author, "qaf_structure_form", place)).spare.find((f) => f.key !== key);
    await must(T("cấu trúc phiên bản 2 thay trường thử bằng trường khác"), treeSave([{ key: other.key, label: "", required: false, readonly: false, default: "", widget: other.widget }]));
    await release("cấu trúc phiên bản 2");
    await must(T("ngừng dùng trường thử"), fieldStep("retire", boss, { reason: why }));
    const kept = await call(DB01, "qaf_master_item", { p_code: made.code });
    note(T("bao bì đã nhập giữ nguyên giá trị cũ"), JSON.stringify(kept).includes("Loại A"));
    const last = await call(DB01, "qaf_master_form", { p: { code: made.code } });
    await must(T("ngừng hẳn bao bì thử"), call(DB01, "qaf_master_save", { p: { ...item, type: undefined, code: made.code, schema: last.schema, row_version: last.row_version ?? 1, status: "RETIRED", values: { [key]: "A" } } }));
    await must(T("ngừng hẳn nhóm thử"), call(DB01, "qaf_master_save", { p: { code: group.code, name: plain("Nhóm bao bì thử tự động"), schema: groupForm.schema, row_version: 1, status: "RETIRED", values: {} } }));
    note(T("hai Database giống nhau sau khi dọn"), (await nudge()) && (await same("qaf_form", { id: next.id })) && (await same("qaf_field", { key })) && (await same("qaf_structure", place)));
  }

  async function flow(db, people) {
    const T = (name) => `${db.name}: ${name}`;
    const as = (who, fn, args) => rpc(db, people[who].token, fn, args);
    const choices = await must(T("đọc danh mục để lập phiếu"), as("thu.kt1", "qaf_choices"));
    const find = (type, code) => choices.items.find((i) => i.type === type && (!code || i.code === code));
    const object = find("MAT", OBJECT);
    if (!object || !choices.forms.some((f) => f.code === FORM)) throw new Error(`Chưa có biểu mẫu ${FORM} hoặc đối tượng ${OBJECT}. Hãy chọn tệp dữ liệu giả rồi chạy lại.`);
    const p = { form: FORM, factory: String(choices.entry_factories[0]), package: String(object.id), request: crypto.randomUUID() };
    const [made, twice] = await Promise.all([must(T("tạo phiếu QC-BM-05"), as("thu.kt1", "qaf_record_create", { p })), as("thu.kt1", "qaf_record_create", { p })]);
    note(T("gửi hai lần cùng lúc chỉ tạo một phiếu"), made.id === twice.id, made.record);
    note(T("mã phiếu đúng dải"), (Number(made.record.match(/-(\d{6})(?=\D|$)/)[1]) >= 500001) === (db === DB02), made.record);
    const page = (id, who = "thu.kt1") => as(who, "qaf_record", { p_id: id });
    const save = (who, id, version, more, save_id = crypto.randomUUID()) => as(who, "qaf_record_save", { p_id: id, p: { row_version: version, save_id, session: who, ...more } });
    // Hai người (hoặc hai cửa sổ) gửi cùng một lúc từ cùng một bản: đúng một bên được ghi.
    const race = async (name, id, who) => {
      let good = 0;
      for (let n = 1; n <= 5; n += 1) {
        const { row_version } = await page(id);
        const both = await Promise.all(who.map((w, i) => outcome(save(w, id, row_version, { fields: { note: `Lần ${n}, bên ${i + 1}` } }))));
        const after = await page(id);
        const won = both.findIndex((r) => r.value);
        if (both.filter((r) => r.value).length === 1 && both.filter((r) => r.error?.code === "STALE").length === 1 && after.note === `Lần ${n}, bên ${won + 1}` && after.row_version === row_version + 1) good += 1;
      }
      note(T(name), good === 5, `${good}/5 lượt: một bên lưu, bên kia được báo và không ghi đè`);
    };
    const finish = async (id, who = "thu.kt1") => {
      let v = await page(id);
      const samples = Object.fromEntries(v.samples.map((i) => [i.id, Object.fromEntries(i.cells.map(([no]) => [no, i.type === "NUMERIC" ? middle(i.limits) : "PASS"]))]));
      const answer = await must(T("nhập đủ mẫu và điều kiện"), save(who, id, v.row_version, { samples, conds: Object.fromEntries(v.conditions.map((c) => [c.code, "PASS"])) }));
      note(T("Database đánh giá Đạt"), answer.conclusion.overall === "PASS", `${answer.conclusion.overall_name}; ${v.std?.label}`);
      const last = await must(T("chọn kết luận"), save(who, id, answer.row_version, { conclusion: { final: "ACCEPT", basis: answer.conclusion.now } }));
      const go = async (person, name, stepName) => { v = await page(id, person); return must(T(name), as(person, "qaf_record_step", { p_id: id, p_step: stepName, p: { seen: String(v.row_version) } })); };
      v = last;
      await go(who, "nộp phiếu", "SUBMIT");
      await refused(T("người nộp không tự giám sát được"), as(who, "qaf_record_step", { p_id: id, p_step: "CHECK", p: { seen: String((await page(id)).row_version) } }), ["NOT_ALLOWED"]);
      await go("thu.gs1", "giám sát", "CHECK");
      await go("thu.pd1", "phê duyệt", "APPROVE");
    };
    const id = made.id;
    const first = await page(id);
    const supplier = first.groups.flatMap((g) => g.cells ?? []).find((c) => c.key === "supplier_org")?.options?.[0]?.[0];
    const unit = first.lots?.uoms?.find(([, name]) => /bao/i.test(name))?.[0] ?? first.lots?.uoms?.[0]?.[0];
    const save_id = crypto.randomUUID();
    const head = { fields: { supplier_org: supplier, received_date: "2026-12-20", inspection_date: "2026-12-20" }, lots: { rows: [{ n: 1, pd: "2026-12-01", ml: `THU ${Date.now()}`, qty: "120", uom: unit, exp: "" }], del: [] } };
    const one = await must(T("lưu thông tin và lô"), save("thu.kt1", id, first.row_version, head, save_id));
    const same = await must(T("gửi lại lần lưu đã nhận"), save("thu.kt1", id, first.row_version, head, save_id));
    note(T("gửi lại không ghi thêm"), same.row_version === one.row_version, `bản ${same.row_version}`);
    await race("một người mở hai cửa sổ, lưu cùng lúc", id, ["thu.kt1", "thu.kt1"]);
    await refused(T("người khác không sửa phiếu nháp của mình"), save("thu.kt2", id, (await page(id)).row_version, { fields: { note: "x" } }), ["NOT_ALLOWED"]);
    await finish(id);
    const frozen = await page(id);
    await refused(T("phiếu đã duyệt không sửa được"), save("thu.kt1", id, frozen.row_version, { fields: { note: "x" } }), ["STALE", "NOT_ALLOWED"]);
    await refused(T("phiếu đã duyệt không đổi tiêu chuẩn được"), as("thu.ql1", "qaf_restandard_preview", { p_id: id }), ["REFUSED", "STALE", "NOT_ALLOWED"]);
    const again = await must(T("mở lại, tạo Revision 2"), as("thu.ql1", "qaf_record_step", { p_id: id, p_step: "REOPEN", p: { reason: "Thử mở lại: ghi sai ngày kiểm tra" } }));
    let v = await page(again.id);
    note(T("Revision mới giữ tiêu chuẩn cũ"), v.rev === 2 && v.std.label === frozen.std.label, v.std.label);
    await race("hai người lưu cùng một phiếu cùng lúc", again.id, ["thu.kt1", "thu.kt2"]);
    v = await page(again.id);
    await must(T("sửa ngày kiểm tra sang ngày của tiêu chuẩn mới"), save("thu.kt2", again.id, v.row_version, { fields: { inspection_date: "2026-12-22" } }));
    await refused(T("người kiểm tra không đổi tiêu chuẩn được"), as("thu.kt1", "qaf_restandard_preview", { p_id: again.id }), ["NOT_ALLOWED"]);
    const preview = await must(T("xem trước đổi tiêu chuẩn"), as("thu.ql1", "qaf_restandard_preview", { p_id: again.id }));
    await refused(T("đổi tiêu chuẩn phải có lý do"), as("thu.ql1", "qaf_restandard", { p_id: again.id, p_reason: "", p_mark: preview.mark }), ["REFUSED"]);
    await must(T("đổi tiêu chuẩn có lý do"), as("thu.ql1", "qaf_restandard", { p_id: again.id, p_reason: "Ngày kiểm tra thuộc tiêu chuẩn mới", p_mark: preview.mark }));
    v = await page(again.id);
    note(T("Revision 2 theo tiêu chuẩn mới"), v.std.label !== frozen.std.label, `${preview.old} → ${v.std.label}`);
    const log = await must(T("đọc lịch sử"), as("thu.ql1", "qaf_record_history", { p_id: again.id }));
    note(T("nhật ký ghi lý do đổi tiêu chuẩn"), log.audit.some((a) => a.action === "STANDARD_CHANGE" && a.after?.reason));
    await finish(again.id);
    // Tạo thật hai loại tệp từ dữ liệu của Database, chỉ không tải về máy.
    for (const [format, start] of [["xlsx", "PK"], ["pdf", "%PDF-"]]) {
      const data = await must(T(`lấy nội dung để xuất ${format}`), as("thu.gs1", "qaf_record_export", { p_id: again.id, p_format: format }));
      const blob = format === "pdf" ? await recordPdf(data, await loadFonts()) : await recordXlsx(data);
      note(T(`tạo được tệp ${format}`), (await blob.slice(0, start.length).text()) === start && blob.size > 4000 && data.label === again.record && data.indicators.length > 0 && data.confirms.length === 3 && data.data_use === "TEST", `${data.label}, ${Math.round(blob.size / 1024)} KB`);
    }
    await refused(T("loại tệp lạ bị từ chối"), as("thu.gs1", "qaf_record_export", { p_id: again.id, p_format: "docx" }), ["REFUSED"]);
    const stranger = await outcome(rpc(db, null, "qaf_record_export", { p_id: again.id, p_format: "pdf" }));
    note(T("khách chưa đăng nhập không xuất được"), [401, 403].includes(stranger.error?.status), stranger.error?.message ?? "Không bị từ chối");
    const kept = await must(T("đọc lại lịch sử"), as("thu.ql1", "qaf_record_history", { p_id: again.id }));
    note(T("mỗi lần xuất có một dòng nhật ký"), kept.audit.filter((a) => a.action === "EXPORT" && a.user === "thu.gs1").length === 2);
    v = await page(id);
    note(T("bản duyệt trước giữ nguyên tiêu chuẩn và số liệu"), v.status === "SUPERSEDED" && v.std.label === frozen.std.label && JSON.stringify([v.samples, v.lots, v.decision]) === JSON.stringify([frozen.samples, frozen.lots, frozen.decision]), v.std.label);
    return made.record.replace(/ .*$/, "");
  }

  async function combined(codes) {
    const list = new RecordList({ form: FORM });
    const rows = [];
    while (list.more && rows.length < 2000) { const part = await list.next(50); if (!part.length) break; rows.push(...part); }
    note("Danh sách gộp hai Database: đủ, không trùng", rows.length === list.total && new Set(rows.map((r) => r.id)).size === rows.length && codes.every((c) => rows.some((r) => r.code === c || r.record.startsWith(c))), `${rows.length}/${list.total} phiếu`);
    const work = await myWork({});
    note("Công việc của tôi đọc được cả hai Database", !work.missing.length, work.missing.join(", "));
    for (const code of codes) note(`Mở theo mã ${code}`, Boolean(await findRecord(code)));
    note("Phiên đang dùng của người quản trị không bị ảnh hưởng", (await call(DB01, "qaf_me")).id === me.id);
  }

  // Đọc lại một phần trong tệp Excel vừa tạo.
  const unpack = async (blob, path) => {
    const bytes = new Uint8Array(await blob.arrayBuffer()), view = new DataView(bytes.buffer), end = bytes.length - 22;
    for (let at = view.getUint32(end + 16, true), n = view.getUint16(end + 10, true); n; n--) {
      const size = view.getUint16(at + 28, true), name = new TextDecoder().decode(bytes.subarray(at + 46, at + 46 + size)), from = view.getUint32(at + 42, true);
      if (name === path) {
        const start = from + 30 + view.getUint16(from + 26, true) + view.getUint16(from + 28, true), part = blob.slice(start, start + view.getUint32(at + 20, true));
        return view.getUint16(at + 10, true) ? new Response(part.stream().pipeThrough(new DecompressionStream("deflate-raw"))).text() : part.text();
      }
      at += 46 + size + view.getUint16(at + 30, true) + view.getUint16(at + 32, true);
    }
    throw new Error(`Không có ${path}`);
  };

  async function dataset(people, codes) {
    const as = (user) => (db, name, args) => rpc(db, people[user].token, name, args), T = (text) => `Xuất tổng hợp: ${text}`;
    const filter = { form: FORM, rev: "all", status: "ALL" };
    const sizes = [];
    for (const db of DATABASES) sizes.push(await must(T(`đếm phạm vi, ${db.name}`), as("thu.ql1")(db, "qaf_dataset_size", { p: filter })));
    const total = sizes.reduce((n, s) => n + s.total, 0), start = performance.now();
    const { name, blob, data } = await must(T("tạo một tệp từ hai Database"), makeDataset(filter, sizes[0].environment, sizes[0].use, () => true, as("thu.ql1")));
    const seconds = ((performance.now() - start) / 1000).toFixed(1), sheet = await unpack(blob, "xl/worksheets/sheet1.xml"), strings = await unpack(blob, "xl/sharedStrings.xml");
    note(T("số dòng trong tệp bằng tổng số dòng hai Database báo"), sheet.split("<row ").length - 2 === total && data.total === total && sizes.every((s) => s.total > 0), `${sizes.map((s) => s.total).join(" + ")} = ${total} dòng, ${Math.round(blob.size / 1024)} KB, ${seconds} giây`);
    note(T("có phiếu của cả hai Database, một trang tính, đủ cột"), codes.every((c) => strings.includes(`>${c}<`)) && (await unpack(blob, "xl/workbook.xml")).split("<sheet ").length === 2 && sheet.split("</row>")[0].split("<c ").length - 1 === COLUMNS.length, `${codes.join(", ")}; ${COLUMNS.length} cột`);
    note(T("tên tệp có môi trường và thời điểm"), /^QA-FORM_(FAKE|REAL)(_UAT)?_du_lieu_tong_hop_\d{8}_\d{6}\.xlsx$/.test(name), name);
    const away = await outcome(makeDataset(filter, sizes[0].environment, sizes[0].use, () => true, (db, fn, args) => (db === DB02 && fn === "qaf_dataset_rows" ? Promise.reject(new ApiError("mất mạng giả", { status: 0 })) : as("thu.ql1")(db, fn, args))));
    note(T("mất một Database giữa chừng thì không có tệp"), Boolean(away.error), away.error?.message ?? "Vẫn tạo tệp");
    for (const db of DATABASES) {
      await refused(T(`người kiểm tra không có quyền, ${db.name}`), as("thu.kt1")(db, "qaf_dataset_begin", { p: filter, p_name: fileName("FAKE", "TEST"), p_ticket: null }), ["NOT_ALLOWED"]);
      const guest = await outcome(rpc(db, null, "qaf_dataset_size", { p: {} }));
      note(T(`khách chưa đăng nhập bị từ chối, ${db.name}`), [401, 403].includes(guest.error?.status), guest.error?.message ?? "Không bị từ chối");
      await refused(T(`mã lần xuất lạ bị từ chối, ${db.name}`), as("thu.ql1")(db, "qaf_dataset_rows", { p_ids: [data.order[0].id], p_ticket: 1 }), ["EXPIRED"]);
      await refused(T(`tên tệp lạ bị từ chối, ${db.name}`), as("thu.ql1")(db, "qaf_dataset_begin", { p: filter, p_name: "../la.xlsx", p_ticket: null }), ["REFUSED"]);
    }
    const none = await outcome(makeDataset({ form: FORM, q: `không có ${Date.now()}` }, sizes[0].environment, sizes[0].use, () => true, as("thu.ql1")));
    note(T("phạm vi trống được báo rõ"), none.error?.code === "REFUSED", none.error?.message ?? "Vẫn tạo tệp");
    const list = new RecordList({ form: FORM }), rows = await list.next(60), ids = rows.map((r) => r.id);
    for (const [format, first] of [["xlsx", "PK"], ["pdf", "%PDF-"]]) {
      const { name: called, blob: made, v } = await must(`Xuất danh sách: tạo tệp ${format} gộp hai Database`, makeList(ids, format, { form: FORM }));
      note(`Xuất danh sách: tệp ${format} đúng loại, đúng thứ tự đang xem`, (await made.slice(0, first.length).text()) === first && v.rows.map((r) => r.id).join() === ids.join() && called.endsWith(format), `${called}, ${ids.length} phiếu, ${Math.round(made.size / 1024)} KB`);
    }
  }

  const ask2 = (name, args) => Promise.all(DATABASES.map((db) => call(db, name, args)));
  const count = async (p) => (await ask2("qaf_records", { p: { ...p, limit: 1 } })).reduce((n, a) => n + a.total, 0);

  // Dashboard: mỗi con số phải bằng số phiếu của danh sách mở ra từ con số đó.
  async function dashboard() {
    const T = (name) => `Dashboard: ${name}`;
    for (const db of DATABASES) {
      const guest = await outcome(rpc(db, null, "qaf_dashboard", { p: {} }));
      note(T(`${db.name} từ chối khách`), [401, 403].includes(guest.error?.status), guest.error?.message ?? "Không bị từ chối");
    }
    const v = merge(await must(T("đọc được cả hai Database"), ask2("qaf_dashboard", { p: {} })));
    const wrong = [];
    const same = async (label, n, p) => { const real = await count(p); if (real !== n) wrong.push(`${label}: ${n} khác ${real}`); };
    for (const [status, n] of Object.entries(v.status)) await same(status, n, { status });
    note(T("số theo trạng thái bằng danh sách phiếu"), !wrong.length, wrong.join("; ") || `${v.all.n} phiếu, ${Object.keys(v.status).length} trạng thái`);
    for (const k of ["ACCEPT", "CONDITIONAL", "PARTIAL", "REJECT"]) await same(k, v.all[k], { status: "APPROVED", conclusion: k });
    for (const [key, row] of [["object", v.object[0]], ["supplier", v.supplier.find((r) => r.id)], ["factory", v.factory[0]]]) if (row) await same(row.code, row.done, { [key]: row.id, status: "APPROVED" });
    note(T("kết quả, nguyên liệu, nhà cung cấp, nhà máy bằng danh sách phiếu"), !wrong.length, wrong.join("; "));
    const add = (rows) => rows.reduce((n, r) => n + r.n, 0);
    note(T("cộng theo tháng, theo đối tượng, theo nhà máy đều bằng tổng"), [v.month, v.object, v.factory, v.supplier].every((rows) => add(rows) === v.all.n), `${add(v.month)}, ${add(v.object)}, ${add(v.factory)}, ${add(v.supplier)}`);
    await refused(T("ngày sai bị từ chối"), call(DB02, "qaf_dashboard", { p: { from: "31/02/2026" } }), ["REFUSED"]);
  }

  // Thùng rác: ai cũng bị từ chối trừ quản trị đã được cấp quyền; xóa rồi khôi phục phiếu và biểu mẫu thử.
  async function bin(people, codes) {
    const T = (name) => `Thùng rác: ${name}`;
    const first = await findRecord(codes[0]);
    for (const db of DATABASES) {
      for (const who of ["thu.pd1", "thu.ql1", "thu.tc1"]) await refused(T(`${db.name} từ chối ${who}`), rpc(db, people[who].token, "qaf_delete", { p: { kind: "record", ref: String(first), reason: "THỬ" } }), ["NOT_ALLOWED"]);
      const guest = await outcome(rpc(db, null, "qaf_trash", { p: {} }));
      note(T(`${db.name} từ chối khách`), [401, 403].includes(guest.error?.status), guest.error?.message ?? "Không bị từ chối");
    }
    if (!me.perms.includes("core.delete_data")) {
      note(T("tài khoản chưa có quyền xóa thì bị từ chối"), (await outcome(call(DB01, "qaf_trash", { p: {} }))).error?.code === "NOT_ALLOWED", "Chưa thử xóa thật: hãy bấm “Cấp mọi quyền cho tôi” ở trang Tài khoản và quyền rồi chạy lại.");
      return;
    }
    for (const [i, code] of codes.entries()) {
      const db = DATABASES[i];
      const p = { kind: "record", ref: String(await findRecord(code)) };
      const before = await count({ all: true });
      await must(T(`xóa phiếu ${code} ở ${db.name}`), call(db, "qaf_delete", { p: { ...p, reason: "THỬ xóa FAKE" } }));
      try {
        const total = merge(await ask2("qaf_dashboard", { p: {} })).status;
        note(T(`phiếu ${code} biến khỏi danh sách, tìm kiếm và Dashboard`), (await count({ all: true })) < before && !(await findRecord(code)) && Object.entries(total).every(([, n]) => n >= 0));
        await refused(T(`không mở được phiếu ${code} đã xóa`), call(db, "qaf_record", { p_id: Number(p.ref) }), ["DELETED", "NOT_FOUND"]);
      } finally {
        await must(T(`khôi phục phiếu ${code}`), call(db, "qaf_restore", { p }));
      }
      note(T(`phiếu ${code} trở lại như cũ`), (await count({ all: true })) === before && Boolean(await findRecord(code)));
    }
    const p = { kind: "form", ref: FORM };
    const forms = async () => (await ask2("qaf_choices", {})).map((c) => c.forms.some((f) => (f.code ?? f[0] ?? f) === FORM));
    note(T("biểu mẫu thử đang chọn được ở cả hai Database"), (await forms()).every(Boolean));
    await must(T(`xóa biểu mẫu ${FORM} ở DB01`), call(DB01, "qaf_delete", { p: { ...p, reason: "THỬ xóa FAKE" } }));
    try {
      note(T("dấu xóa sang DB02 ngay"), await nudge());
      note(T("biểu mẫu đã xóa không còn chọn được ở cả hai Database"), !(await forms()).some(Boolean));
      note(T("trang Thùng rác liệt kê biểu mẫu"), (await call(DB01, "qaf_trash", { p: { limit: 500 } })).rows.some((r) => r.kind === "form" && r.ref === FORM));
      note(T("phiếu đã lập vẫn đọc được"), Boolean((await outcome(call(DB02, "qaf_record", { p_id: Number(await findRecord(codes[1])) }))).value));
    } finally {
      await must(T(`khôi phục biểu mẫu ${FORM}`), call(DB01, "qaf_restore", { p }));
      note(T("khôi phục có ngay ở DB02"), await nudge());
    }
    note(T("biểu mẫu chọn lại được ở cả hai Database"), (await forms()).every(Boolean));
  }

  // Gói mã hóa: tạo, mở, gộp, xem trước nạp lại với khóa tạm chỉ có trong trang này. Không tải tệp nào về và không ghi vào sổ gói.
  async function packs(people, codes) {
    const T = (name) => `Gói: ${name}`, as = (who, unsent = []) => (db, name, args) => (name === "qaf_pack_done" ? (unsent.push(args.p), Promise.resolve(true)) : who ? rpc(db, people[who].token, name, args) : call(db, name, args));
    const boss = me.perms.includes("core.backup_data"), environment = "FAKE", size = (b) => `${Math.round(b / 1024)} KB`;
    for (const db of DATABASES) {
      await refused(T(`${db.name} từ chối người kiểm tra tạo gói`), rpc(db, people["thu.kt1"].token, "qaf_pack_begin", { p: { kind: "ARCHIVE", preview: true } }), ["NOT_ALLOWED"]);
      await refused(T(`${db.name} từ chối người lưu trữ sao lưu cả Database`), rpc(db, people["thu.tc1"].token, "qaf_pack_begin", { p: { kind: "BACKUP", pack_id: crypto.randomUUID() } }), ["NOT_ALLOWED"]);
      await refused(T(`${db.name} từ chối người lưu trữ nạp lại hồ sơ`), rpc(db, people["thu.tc1"].token, "qaf_import", { p: { check: true } }), ["NOT_ALLOWED"]);
      await refused(T(`${db.name} từ chối người lưu trữ phục hồi`), rpc(db, people["thu.tc1"].token, "qaf_load", { p: { step: "check" } }), ["NOT_ALLOWED"]);
      const guest = await outcome(rpc(db, null, "qaf_pack_begin", { p: { kind: "ARCHIVE", preview: true } }));
      note(T(`${db.name} từ chối khách`), [401, 403].includes(guest.error?.status), guest.error?.message ?? "Không bị từ chối");
    }
    try {
      const made = await newKey("ARCHIVE", environment), key = await readKey(made.file), wrong = await readKey((await newKey("ARCHIVE", environment)).file), filter = { form: FORM, status: "ALL" }, unsent = [];
      sendBy(as("thu.tc1", unsent));
      const seen = await must(T("xem trước phạm vi lưu trữ"), previewArchive(filter)), start = performance.now();
      const a = await must(T("tạo gói lưu trữ từ hai Database"), makeArchive({ filter, key: made.public, environment, by: "thu.tc1" })), seconds = ((performance.now() - start) / 1000).toFixed(1), lines = [];
      const { end } = await must(T("mở gói bằng đúng khóa"), readPack(a.blob, [key], (x) => void lines.push(x)));
      const records = lines.filter((x) => x.t === "record");
      note(T("gói đủ phiếu của cả hai Database"), codes.every((c) => records.some((x) => x.code === c)) && records.length === seen.records && end.counts.records === records.length && new Set(records.map((x) => x.db)).size === 2, `${records.length} phiếu, ${size(a.bytes)}, ${seconds} giây`);
      note(T("mã kiểm tra của từng phiếu đúng"), (await Promise.all(records.map(async (x) => (await shaText(x.raw)) === x.sha))).every(Boolean));
      note(T("không có mật khẩu hay khóa trong gói"), !/password|secret_sha|refresh_token|peer_key/i.test(JSON.stringify(lines)));
      const other = await readPack(a.blob, [wrong], () => {}).then(() => "", (e) => e.message);
      note(T("khóa khác không mở được"), other.includes(key.id), other || "Vẫn mở được");
      const bytes = new Uint8Array(await a.blob.arrayBuffer()); bytes[bytes.length >> 1] ^= 1;
      const broken = await readPack(new Blob([bytes]), [key], () => {}).then(() => "", (e) => e.message);
      note(T("sửa một bit thì bị phát hiện"), Boolean(broken), broken || "Không phát hiện");
      await refused(T("Database không ghi sổ gói dùng khóa lạ"), rpc(DB01, people["thu.tc1"].token, "qaf_pack_done", { p: unsent[0] }), ["STALE"]);
      const twin = await makeArchive({ filter, key: made.public, environment, by: "thu.tc1" }), file = (x, name) => new File([x.blob], name), both = await must(T("gộp hai gói trùng phạm vi"), mergeArchives({ files: [file(a, "1.qafa"), file(twin, "2.qafa")], keys: [key], key: made.public, by: "thu.tc1" }));
      note(T("phiếu trùng chỉ giữ một"), both.counts?.records === records.length && both.twice === records.length, `${both.counts?.records} phiếu, ${both.twice} phiếu trùng`);
      if (!boss) return void note(T("tài khoản chưa có quyền sao lưu thì bị từ chối"), (await outcome(call(DB01, "qaf_pack_begin", { p: { kind: "BACKUP", pack_id: crypto.randomUUID() } }))).error?.code === "NOT_ALLOWED", "Chưa thử sao lưu và nạp lại trên hai Database này: hãy bấm “Cấp mọi quyền cho tôi” ở trang Tài khoản và quyền rồi chạy lại.");
      sendBy(as(null));
      const again = await must(T("xem trước nạp lại"), importArchive({ file: file(a, "1.qafa"), keys: [key], check: true }));
      note(T("phiếu đang có không bị nạp trùng"), Object.keys(again.out).join() === "SAME" && again.out.SAME.length === records.length, Object.entries(again.out).map(([k, v]) => `${k}: ${v.length}`).join(", "));
      const kb = await newKey("BACKUP", environment), rb = await readKey(kb.file), from = performance.now(), full = await must(T("sao lưu toàn bộ hai Database"), makeBackup({ key: kb.public, environment })), took = ((performance.now() - from) / 1000).toFixed(1);
      const set = await must(T("mở lại bản sao lưu"), openBackup([file(full, "1.qafb")], [rb]));
      note(T("bản sao lưu đủ phiếu"), DATABASES.every((db) => set.sides[db.name].records.length > 0), `${DATABASES.map((db) => `${db.name}: ${set.sides[db.name].records.length} phiếu`).join(", ")}, ${size(full.bytes)}, ${took} giây`);
      for (const db of DATABASES) { const v = await checkRestore(set, db.name); note(T(`${db.name} đang có dữ liệu thì không cho phục hồi đè`), v.problems.length > 0, v.problems.join(" ")); }
    } finally { sendBy(null); }
  }

  async function lock(people) {
    for (const [username, p] of Object.entries(people)) await lockAccount(p).catch((e) => note(`Khóa ${username}`, false, e.message));
    note("Khóa tài khoản được chuyển ngay sang DB02", await nudge());
    const token = people["thu.kt1"]?.token;
    if (token) for (const db of DATABASES) {
      const r = await outcome(rpc(db, token, "qaf_me"));
      note(`${db.name}: tài khoản bị khóa mất quyền ngay dù còn phiên đăng nhập`, r.error?.code === "NOT_SIGNED_IN", r.error?.message ?? "Vẫn vào được");
    }
  }

  const run = button("Chạy kiểm tra", async () => {
    const yes = await ask({ title: "Chạy kiểm tra trên hai Database thật?", messages: ["Trang sẽ tạo (hoặc dùng lại) 6 tài khoản thử tên thu.kt1, thu.kt2, thu.gs1, thu.pd1, thu.ql1, thu.tc1, tạo 1 nhóm và 3 bao bì giả, 1 bộ bảng lấy mẫu giả, 1 bộ tiêu chuẩn giả, 1 trường, 1 cấu trúc và 1 biểu mẫu giả, 2 phiếu giả ở mỗi Database, rồi khóa 6 tài khoản đó.", "Không xóa gì: phiếu giả đã duyệt được giữ lại, phiếu lập bằng biểu mẫu giả được hủy; nhóm, bao bì, trường, biểu mẫu giả được chuyển sang ngừng dùng; tiêu chuẩn và bộ bảng giả được thu hồi."], choices: [["ok", "Đồng ý, chạy"]] });
    if (!yes) return;
    results.length = 0;
    body.replaceChildren();
    report.hidden = true;
    let people = {};
    try {
      await setUp();
      people = await team();
      await passwords(people);
      await catalog(people);
      await standards(people);
      await forms(people);
      const codes = [];
      for (const db of DATABASES) codes.push(await flow(db, people));
      await combined(codes);
      await dataset(people, codes);
      await dashboard();
      await bin(people, codes);
      await packs(people, codes);
    } catch (error) {
      if (!String(error.message).startsWith("Dừng ở")) note("Kiểm tra bị dừng", false, error.message);
    } finally {
      if (Object.keys(people).length) await lock(people);
      report.textContent = [`QA-FORM kiểm tra ONLINE ${time(new Date().toISOString())}`, summary.textContent, ...results.map(([g, n, d]) => `${g ? "ĐẠT" : "KHÔNG ĐẠT"} | ${n}${d ? ` | ${d}` : ""}`)].join("\n");
      report.hidden = false;
    }
  });
  fill(main, h("h1", {}, "Kiểm tra tự động trên hai Database"), h("p", {}, "Chỉ dùng dữ liệu giả. Lần đầu, hãy chọn tệp dữ liệu giả (fake_seed.json); các lần sau không cần."), h("p", { class: "buttons" }, file, run), summary, table(["Nội dung", "Kết quả", "Chi tiết"], []), report);
  main.querySelector("tbody").replaceWith(body);
}

function middle(l) {
  if (!l) return "1";
  if (l.exact !== null) return l.exact;
  if (l.lo !== null && l.hi !== null) return String(Math.round(((Number(l.lo) + Number(l.hi)) / 2) * 1000) / 1000);
  return l.lo !== null ? String(Number(l.lo) + 1) : String(Math.max(0, Number(l.hi) / 2));
}

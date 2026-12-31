// Trang thử tải, ngắt kết nối và làm đầy (D5). Chỉ với dữ liệu giả, chỉ khi Database còn ở giai đoạn thử.
import { DATABASES } from "./config.js";
import { lockAccount, openAccount } from "./check.js";
import { ApiError, askToken, call, DB01, DB02, healthAll, nudge, order, rpc } from "./router.js";
import { ask, button, field, fill, h, table, time } from "./ui.js";
import { inspect, Meter, runLoad, step, verify, WRITES } from "./load.js";

export const PLANS = [["QC-BM-05", "MAT", "MAT-900001", /bao/i], ["IQC-CTT-FAKE", "PKG", "PKG-000014", /cái/i]];
const DATE = "2026-12-29"; // ngày có tiêu chuẩn hiệu lực trong bộ dữ liệu giả
const LIMIT = 3000; // mục tiêu: 95% lần lưu xong trong 3 giây
const WHO = { ENTRY: ["thu.kt1", "thu.kt2"], CHECK: ["thu.gs1"], APPROVE: ["thu.pd1"] };
export const cast = (n) => { const check = n >= 9 ? 2 : 1, approve = n >= 10 ? 2 : 1; return { ENTRY: n - check - approve, CHECK: check, APPROVE: approve }; };
const NAMES = { qaf_health: "Hỏi dung lượng", qaf_my_work: "Công việc của tôi", qaf_record: "Mở phiếu", qaf_record_create: "Tạo phiếu", qaf_record_save: "Lưu phiếu", qaf_record_step: "Nộp, giám sát, phê duyệt", qaf_records: "Danh sách phiếu", qaf_record_history: "Lịch sử phiếu" };
const kb = (n) => (n / 1024).toFixed(1).replace(".", ",");
const code = (promise) => promise.then(() => "", (error) => { if (error instanceof ApiError) return error.code || String(error.status); throw error; });

export async function loadPage(main) {
  const body = h("tbody"), summary = h("p", { class: "count" }), live = h("p", { class: "help" }), report = h("pre", { hidden: true }), results = [];
  const people = h("select", {}, [8, 10, 4].map((n) => h("option", { value: n }, `${n} người`))), length = h("select", {}, [[120, "2 phút"], [300, "5 phút"], [30, "30 giây"]].map(([v, t]) => h("option", { value: v }, t)));
  people.value = "10";
  const note = (name, good, detail = "") => {
    results.push([good, name, detail]);
    body.append(h("tr", {}, h("td", {}, name), h("td", { class: good === null ? "" : good ? "good" : "bad" }, good === null ? "SỐ ĐO" : good ? "ĐẠT" : "KHÔNG ĐẠT"), h("td", {}, detail)));
    const judged = results.filter(([g]) => g !== null);
    summary.textContent = `${judged.filter(([g]) => g).length}/${judged.length} mục đạt`;
  };
  const storage = () => Promise.all(DATABASES.map((db) => call(db, "qaf_storage", {})));
  const fillTo = (db, pct) => call(db, "qaf_trial_fill", { p: pct === null ? {} : { pct } });

  async function openTeam(n) {
    const { accounts, factories } = await call(DB01, "qaf_accounts"), factory = factories.find((f) => f.status === "ACTIVE"), choices = await call(DB01, "qaf_choices", {}), users = [], plans = [];
    for (const [form, type, object, unit] of PLANS) {
      const item = choices.items.find((i) => i.type === type && i.code === object);
      if (item && choices.forms.some((f) => f.code === form)) plans.push({ form, factory: String(factory.id ?? factory.code), package: String(item.id), unit });
    }
    if (!factory || !plans.length) throw new Error("Chưa có dữ liệu giả. Hãy chạy “Kiểm tra tự động” trước để nạp.");
    const want = cast(n), open = {};
    for (const name of Object.values(WHO).flat()) open[name] = await openAccount(name, accounts, factory);
    note("Tài khoản thử có ở cả hai Database", await nudge());
    for (const [role, count] of Object.entries(want)) for (let k = 0; k < count; k++) {
      const name = WHO[role][k % WHO[role].length], first = k < WHO[role].length;
      users.push({ name: `${name}/${k + 1}`, role, session: `${name}-${k + 1}`, token: first ? open[name].token : (await askToken(name, open[name].password)).access_token });
    }
    const mine = await rpc(DB01, users[0].token, "qaf_choices", {});
    for (const p of plans) p.factory = String(mine.entry_factories[0]);
    note("Mỗi người ảo có phiên đăng nhập riêng", new Set(users.map((u) => u.token)).size === n, `${want.ENTRY} nhập phiếu, ${want.CHECK} giám sát, ${want.APPROVE} phê duyệt; ${plans.length} biểu mẫu`);
    return { users, plans };
  }
  const lockTeam = async () => {
    const { accounts } = await call(DB01, "qaf_accounts");
    for (const a of accounts.filter((x) => x.active && Object.values(WHO).flat().includes(x.username))) await lockAccount({ ...a, display_name: a.display_name ?? a.name });
    await nudge();
  };

  async function load(users, plans, seconds) {
    const { meter: m, made, wrong } = await runLoad({ users, plans, seconds, pause: 3000, lose: 0.03, date: DATE, tell: (x) => (live.textContent = `Đang chạy ${Math.round((performance.now() - x.start) / 1000)} giây: ${x.made.length} phiếu, ${x.calls.length} lời gọi, ${x.faults.length} lần lỗi mạng.`) });
    live.textContent = "";
    for (const r of m.table()) note(`${NAMES[r.name] ?? r.name} – ${r.db}`, null, `${r.n} lần; giữa ${r.p50} ms, 95% dưới ${r.p95} ms, lâu nhất ${r.max} ms`);
    note("Không người nào bị dừng giữa chừng", !wrong.length, wrong.join("; ") || `${m.calls.length} lời gọi trong ${Math.round(m.took)} giây (${(m.calls.length / m.took).toFixed(1)} lời gọi mỗi giây)`);
    for (const db of DATABASES) {
      const p95 = Math.round(m.p95(WRITES, db.name));
      note(`${db.name}: 95% lần ghi xong trong 3 giây`, p95 > 0 && p95 <= LIMIT, p95 ? `${p95} ms` : "Không có lần ghi nào vào Database này");
    }
    note("Lỗi mạng hoặc máy chủ trong lúc chạy", null, `${m.faults.length} lần${m.faults.length ? `: ${[...new Set(m.faults.map((f) => `${f.db} ${f.status || "không trả lời"} ${f.message}`))].slice(0, 4).join("; ")}` : ""}; giả lập mất câu trả lời ${m.lost} lần`);
    const back = new Meter(), bad = await verify(made, users[0], back), parts = Object.fromEntries(DATABASES.map((d) => [d.name, made.filter((r) => r.db === d.name).length]));
    note("Đọc lại từng phiếu: không mất, không trùng, đúng số liệu", !bad.length && made.length > 0, bad.slice(0, 5).join("; ") || `${made.length} phiếu, ${made.reduce((n, r) => n + r.cells, 0)} ô mẫu`);
    note("Mọi phiếu đã phê duyệt", made.every((r) => r.status === "APPROVED"), `${made.filter((r) => r.status === "APPROVED").length}/${made.length}`);
    note("Router chia phiếu cho cả hai Database", made.length < 10 || Object.values(parts).every((n) => n >= made.length / 10), Object.entries(parts).map(([k, v]) => `${k}: ${v}`).join(", "));
    return made;
  }

  // Ngắt ở phía trình duyệt: mọi lời gọi tới Database đó coi như không có trả lời.
  async function cut(users, plans) {
    const u = users[0], opts = { date: DATE };
    for (const [gone, left] of [[DB02, DB01], [DB01, DB02]]) {
      const m = new Meter(); m.down.add(gone.name);
      const r = await inspect(m, u, plans[0], opts);
      note(`Mất ${gone.name}: phiếu mới vẫn lập và nộp được`, r.db === left.name && r.done, `${r.code} ở ${r.db}`);
    }
    for (const db of DATABASES) {
      const m = new Meter(), r = await inspect(m, u, plans[0], { ...opts, only: db, middle: () => { m.down.add(db.name); setTimeout(() => m.down.delete(db.name), 7000); } });
      const bad = await verify([r], u);
      note(`${db.name} mất kết nối 7 giây khi đang nhập: gửi lại, không mất, không ghi hai lần`, r.done && m.faults.length > 0 && !bad.length, bad.join("; ") || `${r.code}: ${m.faults.length} lần không gửi được rồi gửi lại được`);
    }
  }

  // Giả lập mức đầy bằng hàm chỉ có ở giai đoạn thử; không nhồi dữ liệu thật.
  async function brim(users, plans) {
    const u = users[0], opts = { date: DATE }, pct = async () => (await healthAll()).map((s) => s.health?.used_pct);
    try {
      await fillTo(DB01, 70); await fillTo(DB02, 30);
      let m = new Meter(), r = await inspect(m, u, plans[0], opts);
      note("DB01 tới 70%: phiếu mới sang DB02", r.db === "DB02", `${(await pct()).join("% / ")}%; ${r.code}`);
      await fillTo(DB01, 30); await fillTo(DB02, 70);
      r = await inspect(m, u, plans[0], opts);
      note("DB02 tới 70%: phiếu mới sang DB01", r.db === "DB01", `${(await pct()).join("% / ")}%; ${r.code}`);
      const open = [];
      for (const db of DATABASES) {
        await fillTo(DB01, null); await fillTo(DB02, null);
        // phiếu bắt đầu lúc còn chỗ, Database đầy khi đang nhập dở
        const half = await inspect(m, u, plans[0], { ...opts, only: db, middle: () => fillTo(db, 85) });
        open.push(half);
        note(`${db.name} tới 85% khi đang nhập: phiếu dở vẫn lưu và nộp được`, half.done, half.code);
        const refused = await code(m.ask(u, db, "qaf_record_create", { p: { form: plans[0].form, factory: plans[0].factory, package: plans[0].package, request: crypto.randomUUID() } }));
        note(`${db.name} tới 85%: Database từ chối phiếu mới`, refused === "NO_NEW_RECORDS", refused || "Không bị từ chối");
        r = await inspect(m, u, plans[0], opts);
        note(`${db.name} tới 85%: phiếu mới tự sang bên kia`, r.db !== db.name && r.done, r.code);
      }
      await fillTo(DB01, 85); await fillTo(DB02, 85);
      const none = await code(inspect(m, u, plans[0], opts));
      note("Hai bên đều 85%: dừng nhận phiếu mới, báo rõ", none === "NO_NEW_RECORDS" && !order(await healthAll()).length, none || "Vẫn nhận");
      const [gs, pd] = [users.find((x) => x.role === "CHECK"), users.find((x) => x.role === "APPROVE")];
      for (const [i, x] of open.entries()) {
        const db = DATABASES[i];
        let page = await m.ask(gs, db, "qaf_record", { p_id: x.id }); await step(m, gs, db, x.id, "CHECK", page.row_version);
        page = await m.ask(pd, db, "qaf_record", { p_id: x.id }); await step(m, pd, db, x.id, "APPROVE", page.row_version);
        const out = await m.ask(gs, db, "qaf_record_export", { p_id: x.id, p_format: "xlsx" });
        note(`Hai bên đều 85%: ${db.name} vẫn giám sát, phê duyệt, xuất tệp`, (await m.ask(u, db, "qaf_record", { p_id: x.id })).status === "APPROVED" && out.indicators.length > 0, x.code);
      }
    } finally {
      for (const db of DATABASES) await fillTo(db, null);
    }
    note("Bỏ giả lập: hai bên nhận phiếu lại", order(await healthAll()).length === 2, `${(await pct()).join("% / ")}%`);
  }

  // Một phiếu từ lập đến phê duyệt, đếm số byte Database trả về cho trình duyệt.
  async function weigh(users, plans) {
    const [u, gs, pd] = ["ENTRY", "CHECK", "APPROVE"].map((r) => users.find((x) => x.role === r)), out = [];
    for (const plan of plans) {
      const m = new Meter({ weigh: true }), r = await inspect(m, u, plan, { date: DATE }), db = DATABASES.find((d) => d.name === r.db);
      for (const [who, name] of [[gs, "CHECK"], [pd, "APPROVE"]]) {
        await Promise.all(DATABASES.flatMap((d) => [m.ask(who, d, "qaf_my_work", { p: { limit: 200 } })]));
        const page = await m.ask(who, db, "qaf_record", { p_id: r.id }); await step(m, who, db, r.id, name, page.row_version);
        await m.ask(who, db, "qaf_record", { p_id: r.id });
      }
      const down = m.calls.reduce((n, c) => n + c.down, 0), page = await m.ask(u, db, "qaf_record", { p_id: r.id }), cells = page.samples.reduce((n, i) => n + i.cells.length, 0);
      note(`Dữ liệu tải về cho một phiếu ${plan.form}`, null, `${kb(down)} KB sau nén, ${m.calls.length - 1} lời gọi, ${page.samples.length} chỉ tiêu, ${cells} ô mẫu`);
      out.push(down);
    }
    return out;
  }

  const run = button("Chạy thử tải", async () => {
    const n = Number(people.value), seconds = Number(length.value);
    const yes = await ask({ title: "Chạy thử tải trên hai Database thật?", messages: [`Trang mở 4 tài khoản thử (thu.kt1, thu.kt2, thu.gs1, thu.pd1), chia thành ${n} phiên làm việc cùng lúc trong ${Math.round(seconds / 6) / 10} phút, lập khoảng ${Math.max(4, Math.round(cast(n).ENTRY * seconds / 28)) + 14} phiếu giả, thử mất kết nối và giả lập đầy 70%, 85%, rồi khóa 4 tài khoản.`, "Phiếu giả nằm lại trong Database. Trong vài phút giả lập đầy, người khác không lập được phiếu mới. Đừng đóng trang khi đang chạy."], choices: [["ok", "Chạy"]] });
    if (!yes) return;
    results.length = 0; body.replaceChildren(); report.hidden = true;
    let opened = false;
    try {
      const states = await healthAll();
      note("Hai Database sẵn sàng", order(states).length === 2, states.map((s) => `${s.db.name}: ${s.health?.used_mb ?? "?"} MB, ${s.health?.records ?? "?"} phiếu`).join("; "));
      if (states.some((s) => s.health?.stage !== "TEST")) throw new Error("Database không còn ở giai đoạn thử nên không chạy.");
      opened = true;
      const { users, plans } = await openTeam(n), before = await storage();
      await load(users, plans, seconds);
      const after = await storage();
      for (const [i, b] of after.entries()) {
        const a = before[i], more = b.revisions - a.revisions;
        note(`Dung lượng ${b.db}`, null, `${b.real_mb} / ${b.limit_mb} MB; ${more} phiếu mới làm các bảng phiếu tăng ${kb(b.record_bytes - a.record_bytes)} KB (${more ? kb((b.record_bytes - a.record_bytes) / more) : "?"} KB mỗi phiếu); tính cả bảng: ${kb(b.record_bytes / Math.max(1, b.revisions))} KB mỗi phiếu`);
        note(`${b.db} dưới 70% hạn mức`, b.real_mb / b.limit_mb < 0.7, `${((b.real_mb * 100) / b.limit_mb).toFixed(1)}%`);
      }
      await weigh(users, plans);
      await cut(users, plans);
      await brim(users, plans);
    } catch (error) {
      note("Bị dừng", false, error.message);
    } finally {
      live.textContent = "";
      for (const db of DATABASES) await fillTo(db, null).catch((e) => note(`Bỏ giả lập ở ${db.name}`, false, `${e.message} Tự hết sau 10 phút.`));
      if (opened) await lockTeam().then(() => note("Đã khóa các tài khoản thử", true), (e) => note("Khóa tài khoản thử", false, e.message));
      report.textContent = [`QA-FORM thử tải ONLINE ${time(new Date().toISOString())} – ${n} người, ${seconds} giây`, summary.textContent, ...results.map(([g, name, d]) => `${g === null ? "SỐ ĐO" : g ? "ĐẠT" : "KHÔNG ĐẠT"} | ${name}${d ? ` | ${d}` : ""}`)].join("\n");
      report.hidden = false;
    }
  });
  fill(main, h("h1", {}, "Thử tải, mất mạng, đầy dung lượng"), h("p", {}, "Nhiều người ảo cùng lập và duyệt phiếu giả trên hai Database thật, nghỉ khoảng 3 giây giữa hai thao tác."),
    h("div", { class: "filter" }, field("Số người cùng lúc", people), field("Thời gian", length)), h("p", { class: "buttons" }, run), live, summary, table(["Nội dung", "Kết quả", "Chi tiết"], []), report);
  main.querySelector("tbody").replaceWith(body);
}

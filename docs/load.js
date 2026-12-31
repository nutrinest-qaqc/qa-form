// Thử tải: nhiều người ảo cùng lập, giám sát, phê duyệt phiếu giả qua đúng các lời gọi mà trang Web dùng, có thời gian nghỉ giữa các thao tác.
// Mỗi người có phiên đăng nhập riêng. Chạy xong thì đọc lại từng phiếu để tìm phiếu mất, trùng hoặc sai nội dung.
import { DATABASES } from "./config.js";
import { ApiError, dbOf, order, rpc } from "./router.js";

const nap = (ms) => new Promise((r) => setTimeout(r, ms));
const shake = (ms) => ms * (0.6 + Math.random() * 0.8);
const pickOf = (list) => list[Math.floor(Math.random() * list.length)];
export const WRITES = ["qaf_record_create", "qaf_record_save", "qaf_record_step"];
export const quantile = (list, q) => (list.length ? [...list].sort((a, b) => a - b)[Math.min(list.length - 1, Math.ceil(list.length * q) - 1)] : 0);

const packed = async (text) => (await new Response(new Blob([text]).stream().pipeThrough(new CompressionStream("gzip"))).arrayBuffer()).byteLength;

export class Meter {
  // weigh: đo thêm cỡ câu trả lời sau khi nén, gần với số Supabase tính vào hạn mức truyền dữ liệu.
  constructor({ weigh = false } = {}) { this.calls = []; this.faults = []; this.lost = 0; this.down = new Set(); this.weigh = weigh; this.start = performance.now(); }
  // Một lời gọi như trang Web: mất kết nối thì gửi lại đúng nội dung đó. lose: tỷ lệ câu trả lời bị vứt đi như khi mất mạng sau lúc Database đã ghi.
  async ask(user, db, name, args, { lose = 0, tries = 8 } = {}) {
    for (let turn = 1; ; turn++) {
      const from = performance.now();
      try {
        if (this.down.has(db.name)) throw new ApiError("Không kết nối được máy chủ.");
        const value = await rpc(db, user.token, name, args), ms = performance.now() - from;
        this.calls.push({ name, db: db.name, ms, at: from - this.start, down: this.weigh ? await packed(JSON.stringify(value ?? null)) : 0 });
        if (turn === 1 && Math.random() < lose) { this.lost += 1; if (name === "qaf_record_step") return null; continue; }
        return value;
      } catch (error) {
        if (error.status !== 0 && error.status < 500 && error.status !== 429) throw error;
        this.faults.push({ name, db: db.name, status: error.status, message: error.message, at: from - this.start, meant: this.down.has(db.name) });
        if (turn >= tries) throw error;
        await nap(Math.min(1000 * turn, 3000));
      }
    }
  }
  table(name) {
    const rows = [];
    for (const fn of name ? [name] : [...new Set(this.calls.map((c) => c.name))].sort()) for (const db of DATABASES) {
      const ms = this.calls.filter((c) => c.name === fn && c.db === db.name).map((c) => c.ms);
      if (ms.length) rows.push({ name: fn, db: db.name, n: ms.length, p50: Math.round(quantile(ms, 0.5)), p95: Math.round(quantile(ms, 0.95)), max: Math.round(Math.max(...ms)) });
    }
    return rows;
  }
  p95(names, db = null) { return Math.round(quantile(this.calls.filter((c) => names.includes(c.name) && (!db || c.db === db)).map((c) => c.ms), 0.95)); }
}

// Nội dung trang gửi lên khi lưu: luôn là toàn bộ các ô đang có, không chỉ ô vừa đổi.
function fillHead(page, date, mark, unit) {
  const out = { fields: {}, extra: {}, conds: {}, units: {}, samples: {} };
  for (const c of page.groups.flatMap((g) => g.cells ?? [])) {
    if (c.ro || c.kind !== "field") continue;
    const first = c.options?.find(([v]) => v !== "")?.[0];
    out[c.group][c.key] = String(c.value || (c.key === "note" ? mark : !c.star ? "" : c.type === "date" ? date : first !== undefined ? first : /int|decimal|number/.test(c.type) ? "4" : mark));
  }
  out.fields.inspection_date = date; out.fields.received_date = date;
  if (page.lots) out.lots = { rows: [{ n: 1, pd: date.slice(0, 8) + "01", ml: page.lots.ml ? mark : "", qty: "1200", ...(page.lots.uoms ? { uom: page.lots.uoms.find(([, n]) => (unit ?? /bao/i).test(n))?.[0] ?? page.lots.uoms[0]?.[0] } : {}), exp: "" }], del: [] };
  return out;
}
const middle = (l) => (!l ? "1" : l.exact !== null ? l.exact : l.lo !== null && l.hi !== null ? String(Math.round(((Number(l.lo) + Number(l.hi)) / 2) * 1000) / 1000) : l.lo !== null ? String(Number(l.lo) + 1) : String(Math.max(0, Number(l.hi) / 2)));

// Lập một phiếu từ đầu đến lúc nộp. rest: nghỉ giữa hai thao tác; only: ép vào một Database; middle: việc xen vào lúc phiếu đang nhập dở.
export async function inspect(m, user, plan, { date, rest = async () => {}, lose = 0, only = null, middle: half = null }) {
  const health = await Promise.all(DATABASES.map((db) => m.ask(user, db, "qaf_health", {}, { tries: 1 }).then((h) => ({ db, health: h }), () => ({ db, health: null }))));
  const p = { form: plan.form, factory: plan.factory, package: plan.package, request: crypto.randomUUID() }, places = only ? [only] : order(health, p.request);
  let made = null;
  for (const db of places) {
    try { made = { ...(await m.ask(user, db, "qaf_record_create", { p }, { lose })), db }; break; } catch (error) { if (error.code !== "NO_NEW_RECORDS") throw error; }
  }
  if (!made) throw new ApiError("Không Database nào nhận phiếu mới.", { status: 400, code: "NO_NEW_RECORDS" });
  const { db, id } = made, mark = `THU TAI ${p.request.slice(0, 8)}`, r = { id, code: made.record, db: db.name, form: plan.form, mark, by: user.name, saves: 0, done: false, samples: {} };
  m.made?.push(r);
  let page = await m.ask(user, db, "qaf_record", { p_id: id });
  const body = fillHead(page, date, mark, plan.unit);
  const save = async (more = {}) => {
    Object.assign(body, more);
    const answer = await m.ask(user, db, "qaf_record_save", { p_id: id, p: { ...body, row_version: page.row_version, save_id: crypto.randomUUID(), auto: true, session: user.session } }, { lose });
    r.saves += 1; Object.assign(page, answer, { lots: page.lots });
    return answer;
  };
  await rest(); await save();
  page = await m.ask(user, db, "qaf_record", { p_id: id });
  if (body.lots) body.lots.rows[0].id = String(page.lots.rows[0].id);
  const parts = 3, size = Math.ceil(page.samples.length / parts), conds = Object.fromEntries(page.conditions.map((c) => [c.code, "PASS"]));
  if (!page.samples.length) throw new Error(`${r.code}: không có mẫu nào để nhập (${page.std_notice ?? page.std_state ?? ""}).`);
  for (const i of page.samples) body.samples[i.id] = Object.fromEntries(i.cells.map(([no]) => [no, ""]));
  for (let k = 0; k < parts; k++) {
    await rest();
    for (const i of page.samples.slice(k * size, (k + 1) * size)) { body.samples[i.id] = Object.fromEntries(i.cells.map(([no]) => [no, i.type === "NUMERIC" ? middle(i.limits) : "PASS"])); r.samples[i.id] = body.samples[i.id]; }
    await save(k === parts - 1 ? { conds } : {});
    if (k === 0) await half?.(r);
  }
  await rest();
  const last = await save({ conclusion: { final: "ACCEPT", basis: page.conclusion.now } });
  await rest();
  await step(m, user, db, id, "SUBMIT", last.row_version, lose);
  r.done = true;
  return r;
}
// Mất câu trả lời khi chuyển bước thì trang đọc lại phiếu rồi mới quyết định, không gửi lại mù.
export async function step(m, user, db, id, name, seen, lose = 0) {
  const answer = await m.ask(user, db, "qaf_record_step", { p_id: id, p_step: name, p: { seen: String(seen) } }, { lose });
  if (answer) return answer;
  const now = await m.ask(user, db, "qaf_record", { p_id: id });
  if (now.status !== { SUBMIT: "SUBMITTED", CHECK: "CHECKED", APPROVE: "APPROVED" }[name] && !(name === "SUBMIT" && ["CHECKED", "APPROVED"].includes(now.status)) && !(name === "CHECK" && now.status === "APPROVED")) throw new Error(`${now.record}: bước ${name} mất câu trả lời và trạng thái là ${now.status_name}.`);
  return now;
}
const work = async (m, user) => (await Promise.all(DATABASES.map((db) => m.ask(user, db, "qaf_my_work", { p: { limit: 200 } })))).flatMap((w) => w.rows);

// users: [{name, role: ENTRY | CHECK | APPROVE, token, session}]
export async function runLoad({ users, plans, seconds, pause, lose = 0, date, tell = () => {}, meter = new Meter() }) {
  const m = meter, end = performance.now() + seconds * 1000, wrong = [], rest = () => nap(shake(pause));
  m.made ??= [];
  let writing = users.filter((u) => u.role === "ENTRY").length;
  const entry = async (user) => {
    await nap(Math.random() * pause);
    let n = users.indexOf(user);
    while (performance.now() < end) {
      await inspect(m, user, plans[n++ % plans.length], { date, rest, lose });
      await work(m, user);
      await Promise.all(DATABASES.map((db) => m.ask(user, db, "qaf_records", { p: { limit: 20 } })));
      await rest();
    }
  };
  const confirm = async (user) => {
    const [kind, name] = user.role === "CHECK" ? ["check", "CHECK"] : ["approve", "APPROVE"], late = end + 90000;
    let quiet = 0;
    while (performance.now() < late && quiet < 3) {
      const mine = new Set(m.made.map((r) => r.id)), rows = (await work(m, user)).filter((w) => w.kind === kind && mine.has(w.id));
      if (!rows.length) { quiet = writing || user.role === "APPROVE" && m.checking ? 0 : quiet + 1; await nap(shake(Math.max(pause, 500))); continue; }
      quiet = 0;
      const row = pickOf(rows), db = dbOf(row.id), page = await m.ask(user, db, "qaf_record", { p_id: row.id });
      await rest();
      if (!page.flags[kind === "check" ? "can_check" : "can_approve"]) continue; // người khác vừa làm xong
      try { await step(m, user, db, row.id, name, page.row_version, lose); } catch (error) { if (!["STALE", "NOT_ALLOWED"].includes(error.code)) throw error; m.clash = (m.clash ?? 0) + 1; }
      await rest();
    }
  };
  m.checking = users.filter((u) => u.role === "CHECK").length;
  const beat = setInterval(() => tell(m), 1000);
  await Promise.all(users.map((u) => (u.role === "ENTRY" ? entry(u).finally(() => (writing -= 1)) : confirm(u).finally(() => { if (u.role === "CHECK") m.checking -= 1; })).catch((error) => wrong.push(`${u.name}: ${error.message}`))));
  clearInterval(beat); m.took = (performance.now() - m.start) / 1000;
  return { meter: m, made: m.made, wrong };
}

// Đọc lại từng phiếu: đúng một phiếu cho mỗi lần tạo, đủ mẫu, đúng giá trị đã gửi, nhật ký không ghi hai lần.
export async function verify(made, user, meter = new Meter()) {
  const bad = [], seen = new Set();
  let next = 0;
  await Promise.all(Array.from({ length: 4 }, async () => {
    while (next < made.length) {
      const r = made[next++], db = dbOf(r.id), [page, log] = await Promise.all([meter.ask(user, db, "qaf_record", { p_id: r.id }), meter.ask(user, db, "qaf_record_history", { p_id: r.id })]);
      const no = page.record; if (seen.has(no)) bad.push(`${no}: trùng mã`); seen.add(no);
      const same = Object.entries(r.samples).every(([id, cells]) => { const i = page.samples.find((x) => String(x.id) === String(id)); return i && Object.entries(cells).every(([n, v]) => i.cells.some(([k, value]) => String(k) === String(n) && (i.type === "NUMERIC" ? Number(value) === Number(v) : value === v || value === "Đạt"))); });
      if (!same) bad.push(`${no}: giá trị mẫu khác nội dung đã gửi`);
      if (page.lots && page.lots.rows.length !== 1) bad.push(`${no}: ${page.lots.rows.length} dòng lô, đã gửi 1`);
      const count = (a) => log.audit.filter((x) => x.action === a).length, steps = log.audit.filter((x) => x.action === "STATUS").length, want = { DRAFT: 0, SUBMITTED: 1, CHECKED: 2, APPROVED: 3 }[page.status];
      if (count("CREATE") !== 1) bad.push(`${no}: ${count("CREATE")} dòng lập phiếu`);
      if (steps !== want) bad.push(`${no}: ${steps} lần chuyển trạng thái, trạng thái là ${page.status_name}`);
      r.status = page.status; r.cells = page.samples.reduce((n, i) => n + i.cells.length, 0);
    }
  }));
  return bad;
}

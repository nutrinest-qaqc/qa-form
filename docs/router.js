// Data Router: đăng nhập tại DB01, chọn Database cho phiếu mới, gộp danh sách của hai Database.
// Quyền do từng Database tự kiểm tra; ở đây không có quyết định nào về quyền.
import { DATABASES } from "./config.js";

export const [DB01, DB02] = DATABASES;
const TIMEOUT_MS = 12000;
const SESSION_KEY = "qaform.session";
const SESSION_HOURS = 8;

export class ApiError extends Error {
  constructor(message, { status = 0, code = "", details = null } = {}) {
    super(message);
    this.status = status; // 0 = không có trả lời: không biết máy chủ đã làm hay chưa
    this.code = code;
    this.details = details;
  }
}

const parse = (text) => {
  try {
    return JSON.parse(text);
  } catch {
    return null;
  }
};

export async function send(url, options, timeout = TIMEOUT_MS) {
  let response;
  let text;
  try {
    response = await fetch(url, { ...options, signal: AbortSignal.timeout(timeout) });
    text = await response.text();
  } catch {
    throw new ApiError("Không kết nối được máy chủ.", { status: 0 });
  }
  const body = parse(text);
  if (response.ok) return body;
  const message = body?.message || body?.msg || body?.error_description || `Máy chủ báo lỗi ${response.status}.`;
  throw new ApiError(message, {
    status: response.status,
    code: body?.hint || body?.error_code || body?.code || "",
    details: parse(body?.details ?? "") ?? null,
  });
}

// ------------------------------------------------------------------ đăng nhập
// Phiên nằm trong sessionStorage: đóng thẻ trình duyệt là hết, thẻ khác không dùng được. Quá 8 giờ phải đăng nhập lại.
let session = parse(sessionStorage.getItem(SESSION_KEY));
let renewing = null;
let onSignedOut = () => {};

export const whenSignedOut = (fn) => (onSignedOut = fn);
export const signedIn = () => Boolean(session && Date.now() < session.until);
export const mustChange = () => Boolean(session?.mustChange);
export const emailOf = (name) => (name.includes("@") ? name : `${name}@qaform.test`).trim().toLowerCase();

function keep(answer, until) {
  session = {
    token: answer.access_token,
    refresh: answer.refresh_token,
    expires: Date.now() + answer.expires_in * 1000,
    until: until ?? Date.now() + SESSION_HOURS * 3600 * 1000,
    email: answer.user?.email ?? session?.email,
    mustChange: Boolean(answer.user?.user_metadata?.must_change),
  };
  sessionStorage.setItem(SESSION_KEY, JSON.stringify(session));
}

const auth = (path, body, extra = {}, method = "POST") =>
  send(`${DB01.url}/auth/v1/${path}`, {
    method,
    headers: { apikey: DB01.key, "Content-Type": "application/json", ...extra },
    body: JSON.stringify(body),
  });

export const askToken = (name, password) => auth("token?grant_type=password", { email: emailOf(name), password });

export async function signIn(name, password) {
  try {
    keep(await askToken(name, password));
  } catch (error) {
    if (error.status === 400) throw new ApiError("Tên đăng nhập hoặc mật khẩu không đúng.", { status: 400 });
    if (error.status === 429) throw new ApiError("Thử quá nhiều lần. Hãy chờ vài phút.", { status: 429 });
    throw error;
  }
}

export function forget() {
  session = null;
  sessionStorage.removeItem(SESSION_KEY);
}

export async function signOut() {
  const token = session?.token;
  forget();
  if (token) await auth("logout?scope=local", {}, { Authorization: `Bearer ${token}` }).catch(() => {});
}

// Nhiều lời gọi cùng lúc chỉ gia hạn một lần: mã gia hạn dùng được một lần.
async function bearer(force = false) {
  if (!signedIn()) {
    forget();
    onSignedOut("Phiên đăng nhập đã hết hạn.");
    throw new ApiError("Phiên đăng nhập đã hết hạn.", { status: 401, code: "NOT_SIGNED_IN" });
  }
  // Khung “Xem bố cục” dùng chung phiên của thẻ này và có thể vừa gia hạn trước.
  const kept = parse(sessionStorage.getItem(SESSION_KEY));
  if (kept?.expires > session.expires) { session = kept; force = false; }
  if (force || session.expires - Date.now() < 60000) {
    renewing ??= auth("token?grant_type=refresh_token", { refresh_token: session.refresh })
      .then((answer) => keep(answer, session.until))
      .catch((error) => {
        if (error.status === 0) throw error;
        forget();
        onSignedOut("Phiên đăng nhập đã hết hạn.");
        throw new ApiError("Phiên đăng nhập đã hết hạn.", { status: 401, code: "NOT_SIGNED_IN" });
      })
      .finally(() => (renewing = null));
    await renewing;
  }
  return session.token;
}

export async function changePassword(current, next) {
  let fresh;
  try {
    fresh = await askToken(session.email, current); // hỏi lại mật khẩu cũ, không dựa vào phiên đang mở
  } catch (error) {
    throw error.status === 400 ? new ApiError("Mật khẩu hiện tại không đúng.", { status: 400 }) : error;
  }
  const head = { Authorization: `Bearer ${fresh.access_token}` };
  const user = await auth("user", { password: next, current_password: current, data: { must_change: false } }, head, "PUT");
  await auth("logout?scope=others", {}, head).catch(() => {}); // đóng các nơi khác đang đăng nhập
  keep({ ...fresh, user }, session.until);
}

// ------------------------------------------------------------------ gọi hàm của Database
const LONG = new Set(["qaf_fake_load", "qaf_sync_start", "qaf_sync_now", "qaf_dataset_size", "qaf_dataset_begin", "qaf_dataset_rows", "qaf_pack_begin", "qaf_pack_rows", "qaf_pack_refs", "qaf_pack_rest", "qaf_import", "qaf_load"]); // Database cho các hàm này chạy tới 60 giây

export const rpc = (db, token, name, args = {}) =>
  send(`${db.url}/rest/v1/rpc/${name}`, {
    method: "POST",
    headers: { apikey: db.key, "Content-Type": "application/json", ...(token ? { Authorization: `Bearer ${token}` } : {}) },
    body: JSON.stringify(args),
  }, LONG.has(name) ? 62000 : TIMEOUT_MS);

export async function call(db, name, args) {
  try {
    return await rpc(db, await bearer(), name, args);
  } catch (error) {
    if (error.code === "NOT_SIGNED_IN" && error.status === 403) {
      // Tài khoản bị khóa. Ở DB02 có thể chỉ là chưa chép xong danh mục, nên chỉ đăng xuất khi DB01 nói vậy.
      if (db === DB01) {
        forget();
        onSignedOut(error.message);
      }
      throw error;
    }
    if (error.status !== 401) throw error;
    return rpc(db, await bearer(true), name, args); // mã đăng nhập vừa hết hạn
  }
}

export const setPassword = async (username, password) =>
  send(`${DB01.url}/functions/v1/accounts`, {
    method: "POST",
    headers: { apikey: DB01.key, Authorization: `Bearer ${await bearer()}`, "Content-Type": "application/json" },
    body: JSON.stringify({ username, password }),
  }, 30000);

export const currentToken = () => bearer();
export const dbOf = (id) => (Number(id) >= 1e12 ? DB02 : DB01); // mã nội bộ của DB02 bắt đầu từ 10^12
export const split = (ids) => DATABASES.map((db) => [db, ids.filter((id) => dbOf(id) === db)]).filter(([, own]) => own.length);
export const other = (db) => (db === DB01 ? DB02 : DB01);
const both = (name, args) => Promise.allSettled(DATABASES.map((db) => call(db, name, args)));

export async function healthAll() {
  const results = await both("qaf_health");
  return results.map((r, i) => ({ db: DATABASES[i], health: r.value ?? null, error: r.reason ?? null }));
}

// Thứ tự thử khi tạo phiếu. Chênh nhau từ 5% dung lượng, hoặc chỉ một bên đã tới 70%: vào bên trống hơn.
// Chênh ít hơn: chia phiếu cho cả hai để không dồn người dùng vào một máy chủ, bên trống hơn được phần nhiều hơn; mã yêu cầu quyết định bên nào.
// DB02 chỉ được chọn khi danh mục đã bằng DB01.
const NEAR = 5;
export function order(states, request = "") {
  const main = states.find((s) => s.db === DB01)?.health;
  const open = states
    .filter((s) => s.health?.can_create && (s.db === DB01 || !main || s.health.core_no === main.core_no))
    .sort((a, b) => (a.health.used_pct >= 70) - (b.health.used_pct >= 70) || a.health.used_pct - b.health.used_pct);
  const [one, two] = [DB01, DB02].map((db) => open.find((s) => s.db === db)?.health.used_pct);
  if (open.length === 2 && (one >= 70) === (two >= 70) && Math.abs(two - one) < NEAR) {
    const draw = (parseInt(request.slice(0, 8), 16) || 0) / 2 ** 32;
    return draw < 0.5 + (two - one) / (2 * NEAR) ? [DB01, DB02] : [DB02, DB01];
  }
  return open.map((s) => s.db);
}

// Không có trả lời thì chỉ hỏi lại đúng Database đó bằng cùng mã yêu cầu; bên kia có thể tạo trùng.
// Người dùng bấm lại sau đó cũng vậy, kể cả khi Database ấy đang mất kết nối. Database trả lời rõ là không nhận phiếu mới thì mới chuyển sang bên kia.
const unsure = new Map();
export async function createRecord(args, request = crypto.randomUUID()) {
  const p = { ...args, request };
  const make = async (db) => {
    unsure.set(request, db);
    try {
      return await call(db, "qaf_record_create", { p }).catch((error) => {
        if (error.status !== 0) throw error;
        return call(db, "qaf_record_create", { p });
      });
    } catch (error) {
      if (error.status !== 0) unsure.delete(request);
      else error.message = `${db.name} không trả lời nên chưa biết phiếu đã được lập hay chưa. Hãy bấm Lập phiếu lần nữa; hệ thống không lập hai phiếu. Nếu vẫn không được, hãy đóng hộp này và khi có kết nối thì xem lại danh sách phiếu trước khi lập phiếu mới.`;
      throw error;
    }
  };
  let last = new ApiError("Không Database nào nhận phiếu mới. Hãy báo người quản trị.");
  const asked = unsure.get(request);
  for (const db of asked ? [asked, ...order(await healthAll(), request).filter((d) => d !== asked)] : order(await healthAll(), request)) {
    try {
      const made = await make(db);
      unsure.delete(request);
      return made;
    } catch (error) {
      if (error.code !== "NO_NEW_RECORDS") throw error;
      last = error;
    }
  }
  throw last;
}

const later = (a, b) =>
  a.received !== b.received ? (a.received > b.received ? -1 : 1) : a.code !== b.code ? (a.code > b.code ? -1 : 1) : b.rev - a.rev;

// Danh sách gộp, đọc dần theo trang. Mỗi Database giữ vị trí riêng nên không bỏ sót, không lặp.
export class RecordList {
  constructor(filter) {
    this.filter = filter;
    this.parts = DATABASES.map((db) => ({ db, rows: [], after: null, done: false, total: 0, error: null }));
  }
  async #fill(part, size) {
    if (part.rows.length || part.done) return;
    try {
      const answer = await call(part.db, "qaf_records", { p: { ...this.filter, limit: size, after: part.after } });
      const tail = answer.rows.at(-1);
      part.rows = answer.rows;
      part.total = answer.total;
      part.done = answer.rows.length < size;
      if (tail) part.after = [tail.received, tail.code, tail.rev];
    } catch (error) {
      if (error.code === "REFUSED") throw error; // điều kiện lọc sai: báo cho người dùng
      part.error = error;
      part.done = true;
    }
  }
  async next(size = 20) {
    const out = [];
    while (out.length < size) {
      await Promise.all(this.parts.map((part) => this.#fill(part, size)));
      const heads = this.parts.filter((part) => part.rows.length);
      if (!heads.length) break;
      heads.sort((a, b) => later(a.rows[0], b.rows[0]));
      out.push(heads[0].rows.shift());
    }
    return out;
  }
  get more() {
    return this.parts.some((part) => part.rows.length || !part.done);
  }
  get total() {
    return this.parts.reduce((sum, part) => sum + part.total, 0);
  }
  get missing() {
    return this.parts.filter((part) => part.error).map((part) => part.db.name);
  }
}

export async function myWork(filter) {
  const results = await both("qaf_my_work", { p: { ...filter, limit: 200 } });
  const good = results.filter((r) => r.value).map((r) => r.value);
  if (!good.length) throw results[0].reason;
  const counts = {};
  for (const g of good) for (const [kind, n] of Object.entries(g.counts)) counts[kind] = (counts[kind] ?? 0) + n;
  const rows = good.flatMap((g) => g.rows).sort((a, b) => a.sort[0] - b.sort[0] || a.sort[1] - b.sort[1] || later(a, b));
  return { counts, rows, noFactory: good[0].no_factory, missing: DATABASES.filter((_, i) => results[i].reason).map((db) => db.name) };
}

export async function workCount() {
  const results = await both("qaf_my_count", {});
  return results.reduce((sum, r) => sum + (r.value?.n ?? 0), 0);
}

export async function findRecord(code) {
  const results = await both("qaf_record_find", { p_code: code });
  return results.map((r) => r.value).find(Boolean) ?? null;
}

// Đổi danh mục hoặc tài khoản ở DB01 xong thì nhắc DB02 lấy ngay; không được thì DB02 tự hỏi lại mỗi 5 phút.
// Trả về true chỉ khi DB02 đã có đúng bản mới nhất của DB01.
export async function nudge() {
  const state = await call(DB02, "qaf_sync_now", {}).catch(() => null);
  const main = await call(DB01, "qaf_sync_state", {}).catch(() => null);
  return Boolean(state?.ready && !state.error && main && state.no === main.no);
}

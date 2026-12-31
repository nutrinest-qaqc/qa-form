// Data Router: chọn Database cho phiếu mới, gộp danh sách. Quyền do từng Database tự kiểm tra.
const TIMEOUT_MS = 10000;

export class ApiError extends Error {
  constructor(message, status) {
    super(message);
    this.status = status; // 0 = không có trả lời
  }
}

async function send(url, options) {
  let response;
  let body;
  try {
    response = await fetch(url, { ...options, signal: AbortSignal.timeout(TIMEOUT_MS) });
    body = await response.json().catch(() => null);
  } catch {
    throw new ApiError("Không kết nối được", 0);
  }
  if (!response.ok) {
    const text = body?.message || body?.msg || body?.error_description || `Lỗi ${response.status}`;
    throw new ApiError(text, response.status);
  }
  return body;
}

export function signIn(db, email, password) {
  return send(`${db.url}/auth/v1/token?grant_type=password`, {
    method: "POST",
    headers: { apikey: db.key, "Content-Type": "application/json" },
    body: JSON.stringify({ email, password }),
  });
}

export function renew(db, refreshToken) {
  return send(`${db.url}/auth/v1/token?grant_type=refresh_token`, {
    method: "POST",
    headers: { apikey: db.key, "Content-Type": "application/json" },
    body: JSON.stringify({ refresh_token: refreshToken }),
  });
}

export function call(db, bearer, name, args = {}) {
  const headers = { apikey: db.key, "Content-Type": "application/json" };
  if (bearer) headers.Authorization = `Bearer ${bearer}`;
  return send(`${db.url}/rest/v1/rpc/${name}`, { method: "POST", headers, body: JSON.stringify(args) });
}

export async function healthAll(dbs, bearer) {
  const results = await Promise.allSettled(dbs.map((db) => call(db, bearer, "d1_health")));
  return results.map((r, i) => ({ db: dbs[i], health: r.value ?? null, error: r.reason ?? null }));
}

// Database còn trống nhiều hơn; ngang nhau (cùng số %) thì chọn nơi ít phiếu hơn.
export function choose(states) {
  return states
    .filter((s) => s.health?.can_create)
    .sort((a, b) => Math.floor(a.health.used_pct) - Math.floor(b.health.used_pct) || a.health.total - b.health.total)[0]?.db;
}

export async function createSample(dbs, bearer, note, requestId = crypto.randomUUID()) {
  const db = choose(await healthAll(dbs, bearer));
  if (!db) throw new ApiError("Không Database nào nhận phiếu mới", 0);
  const args = { p_request: requestId, p_note: note };
  try {
    return await call(db, bearer, "d1_create", args);
  } catch (error) {
    // Không có trả lời: chỉ hỏi lại đúng Database đó, không tạo ở bên kia.
    if (error.status !== 0) throw error;
    return call(db, bearer, "d1_create", args);
  }
}

export async function listAll(dbs, bearer, limit = 20) {
  const results = await Promise.allSettled(dbs.map((db) => call(db, bearer, "d1_list", { p_limit: limit })));
  const rows = results
    .flatMap((r, i) => (r.value?.rows ?? []).map((row) => ({ ...row, db: dbs[i].name })))
    .sort((a, b) => Date.parse(b.created_at) - Date.parse(a.created_at) || b.code.localeCompare(a.code))
    .slice(0, limit);
  return {
    rows,
    total: results.reduce((sum, r) => sum + (r.value?.total ?? 0), 0),
    missing: dbs.filter((_, i) => results[i].status === "rejected").map((db) => db.name),
  };
}

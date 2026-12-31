// Trang phiếu: dựng theo cấu hình biểu mẫu do Database gửi về, không có phần riêng cho từng biểu mẫu.
// Màn hình chỉ hiển thị và gửi lại. Quyền, tiêu chuẩn, số mẫu, đánh giá và kết luận do Database quyết định.
import { call, currentToken, DB01, dbOf, other } from "./router.js";
import { removeButton } from "./trash.js";
import { $, ask, fill, badge, button, choice, CONCLUSION, dateBox, dateValue, day, fail, field, h, halfDate, isoOf, LEVEL, lines, partial, RESULT, rev, say, select, STATUS, table, time } from "./ui.js";

const AUTOSAVE_MS = 2500;
const PF = { "Đ": "PASS", D: "PASS", P: "PASS", "ĐẠT": "PASS", PASS: "PASS", K: "FAIL", F: "FAIL", "KHÔNG ĐẠT": "FAIL", FAIL: "FAIL", N: "N/A", NA: "N/A", "N/A": "N/A" };
const PF_SHOW = { PASS: "Đ", FAIL: "K", "N/A": "N/A" };
let open = null; // phiếu đang mở

export const leaveRecord = async () => {
  if (!open) return true;
  if (!(await open.flush())) {
    const answer = await ask({ title: "Còn thay đổi chưa lưu", messages: ["Rời trang bây giờ sẽ mất phần chưa lưu."], choices: [["go", "Rời trang, bỏ phần chưa lưu"]], closeText: "Ở lại" });
    if (!answer) return false;
  }
  open.close();
  open = null;
  return true;
};

addEventListener("beforeunload", (event) => {
  if (open?.dirty()) event.preventDefault();
});

// Khoảng cho phép: chỉ để tô màu khi đang gõ; kết quả thật do Database trả về sau khi lưu.
export function outside(text, limits) {
  if (!limits || !/^-?\d+([.,]\d+)?$/.test(text)) return false;
  const v = Number(text.replace(",", "."));
  if (limits.exact !== null) return v !== Number(limits.exact);
  const low = limits.lo !== null && (limits.lo_inc ? v < Number(limits.lo) : v <= Number(limits.lo));
  const high = limits.hi !== null && (limits.hi_inc ? v > Number(limits.hi) : v >= Number(limits.hi));
  return low || high;
}

// Bề rộng, căn lề, vị trí nhãn theo cấu hình của biểu mẫu; không chọn thì theo kiểu dữ liệu.
const CORE_KIND = { factory: "fac", package: "obj", qty_uom: "unit", supplier_org: "org", manufacturer_org: "org", lid_supplier_org: "org", lid_manufacturer_org: "org" };
const TYPE_KIND = { date: "date", time: "time", datetime: "dtime", int: "qty", decimal: "dec", longtext: "long", enum: "enum", pass_fail: "enum" };
function frame(cell) {
  const kind = cell.kind !== "field" ? "auto" : cell.widget === "buttons" && !cell.ro ? "seg" : cell.group === "fields" && CORE_KIND[cell.key] ? CORE_KIND[cell.key] : cell.type === "master_ref" ? "ref" : cell.widget === "textarea" || cell.key === "note" ? "long" : cell.unit?.trim().startsWith("%") ? "pct" : TYPE_KIND[cell.type] ?? "text";
  const v = cell.view ?? {};
  const align = v.align || (["date", "time", "dtime", "unit"].includes(kind) ? "center" : ["qty", "dec", "pct"].includes(kind) ? "right" : "left");
  return `${v.w ? `w-${v.w}` : `k-${kind}`} a-${align}${v.label === "left" ? " l-left" : ""}`;
}

// trial: nhập thử một biểu mẫu. Cùng trang này, nhưng Database tính rồi hoàn tác hết; không tự lưu, không có phiếu.
export async function recordPage(main, id, trial = null) {
  const db = trial ? DB01 : dbOf(id);
  const session = crypto.randomUUID();
  let page;
  let saved; // nội dung lần lưu gần nhất, dạng chuỗi
  let pending = null; // lần gửi chưa biết kết quả
  let timer = null;
  let running = null;
  let halted = ""; // lý do tạm dừng tự lưu
  let basis = "";
  let holdConclusion = null;
  let gone = []; // dòng lô đã lưu mà người dùng bấm xóa
  let elsewhere = [];
  const folded = {}; // nhóm người dùng tự mở hoặc đóng

  const status = h("span", { id: "savestate", role: "status" });
  const setStatus = (text, bad = false) => {
    status.textContent = text;
    status.className = bad ? "bad" : "";
  };

  // -------------------------------------------------------------- đọc nội dung đang có trên màn hình
  const valueOf = (el) => (el.classList.contains("qdate") ? dateValue(el) : el.value.trim());
  const collect = () => {
    const out = { fields: {}, extra: {}, samples: {}, conds: {}, units: {} };
    for (const el of main.querySelectorAll("[data-g]")) {
      const { g, k, n } = el.dataset;
      if (g === "samples") (out.samples[k] ??= {})[n] = el.dataset.pf !== undefined ? el.dataset.pf : el.value.trim();
      else out[g][k] = valueOf(el);
    }
    if (page.lots && page.flags.editable) {
      out.lots = {
        rows: [...main.querySelectorAll("tr[data-lot]")].map((tr, i) => ({
          n: i + 1, ...(tr.dataset.lot ? { id: tr.dataset.lot } : {}),
          ...Object.fromEntries([...tr.querySelectorAll("[data-l]")].map((el) => [el.dataset.l, valueOf(el)])),
        })),
        del: gone,
      };
    }
    const c = Object.fromEntries([...main.querySelectorAll("[data-c]")].map((el) => [el.dataset.c, el.value.trim()]));
    if (Object.keys(c).length) out.conclusion = { ...c, basis: c.final ? basis : "" };
    if (holdConclusion) out.conclusion = holdConclusion;
    return out;
  };
  const dirty = () => Boolean(page?.flags.editable && (pending || JSON.stringify(collect()) !== saved));

  // -------------------------------------------------------------- lưu
  async function send(auto) {
    if (auto && !pending && halfDate()) { schedule(); return false; } // đang gõ dở một ngày: đợi gõ xong
    const content = collect();
    const text = JSON.stringify(content);
    if (!pending && text === saved) return true;
    // Lần trước mất kết nối thì gửi lại đúng nội dung đó trước: Database nhận ra và không ghi hai lần.
    const job = pending ?? { text, p: { ...content, row_version: page.row_version, save_id: crypto.randomUUID(), auto, session } };
    setStatus("Đang lưu…");
    let answer;
    for (;;) {
      try {
        answer = await call(db, "qaf_record_save", { p_id: id, p: job.p });
        break;
      } catch (error) {
        if (error.status === 0) {
          pending = job;
          setStatus("Mất kết nối, chưa lưu. Đang tự thử lại; đừng đóng trang.", true);
          schedule(15000);
          return false;
        }
        pending = null;
        if (error.code === "NEED_CONFIRM") {
          const { messages, choices } = error.details;
          const names = { keep: "Giữ kết quả đã nhập và đánh giá lại", clear: "Xóa kết quả đã nhập", lots: "Đồng ý thay đổi lô" };
          const reply = await ask({ title: "Thay đổi này ảnh hưởng kết quả đã nhập", messages, choices: choices.map((c) => [c, choices.length === 1 && c === "keep" ? "Đồng ý" : names[c], c === "clear" ? "plain" : ""]), closeText: "Chưa lưu" });
          if (reply) {
            if (reply.choice === "lots") job.p.confirm_lots = true;
            else job.p.confirm = reply.choice;
            job.p.save_id = crypto.randomUUID();
            continue;
          }
          halted = "Chưa lưu: thay đổi cần bạn xác nhận. Bấm Lưu để xem lại câu hỏi, hoặc Tải lại để bỏ thay đổi.";
        } else if (error.code === "STALE" || error.code === "NOT_ALLOWED") {
          halted = `${error.message} Bấm Tải lại để xem bản mới nhất.`;
        } else halted = `Chưa lưu: ${lines(error).join(" ")}`;
        setStatus(halted, true);
        return false;
      }
    }
    pending = null;
    halted = "";
    const typedMore = JSON.stringify(collect()) !== job.text;
    const before = JSON.parse(saved);
    const sent = JSON.parse(job.text);
    const shape = (r) => JSON.stringify([r.status, r.std_state, r.standard, r.indicators.map((i) => [i.id, i.n])]);
    const small = shape(answer) === shape(page) && ["fields", "extra", "units", "lots"].every((k) => JSON.stringify(before[k]) === JSON.stringify(sent[k]));
    saved = job.text;
    if (small || typedMore) {
      Object.assign(page, answer, { lots: page.lots });
      // Dòng lô mới vừa có mã trong Database: gắn mã vào dòng để lần sau không tạo thêm.
      if (answer.lots) {
        [...main.querySelectorAll("tr[data-lot]")].forEach((tr, i) => { if (answer.lots[i + 1]) tr.dataset.lot = answer.lots[i + 1]; });
        gone = gone.filter((g) => !sent.lots?.del.includes(g));
      }
      if (!typedMore) saved = JSON.stringify(collect());
      paint();
      if (typedMore) schedule();
    } else await reload();
    setStatus(typedMore ? "Đang nhập…" : `Đã lưu lúc ${time(page.saved_at)}.`);
    return !typedMore || send(auto);
  }
  // Mỗi lúc chỉ một lần gửi; lần sau chờ lần trước.
  const save = (auto = false) => {
    clearTimeout(timer);
    running = (running ?? Promise.resolve()).catch(() => {}).then(() => send(auto));
    return running;
  };
  const schedule = (wait = AUTOSAVE_MS) => {
    clearTimeout(timer);
    timer = setTimeout(() => save(true).catch(fail), wait);
  };
  const changed = () => {
    if (!page.flags.editable) return;
    if (trial) return setStatus("Đã thay đổi, bấm Tính thử để tính lại.");
    halted = "";
    setStatus("Có thay đổi, sắp tự lưu…");
    schedule();
  };
  const flush = async () => {
    clearTimeout(timer);
    if (running) await running.catch(() => {});
    return !dirty() || save(false);
  };

  // -------------------------------------------------------------- các phần của trang
  const control = (cell) => {
    const data = { g: cell.group, k: cell.key };
    const props = { data, oninput: changed, id: `f-${cell.group}-${cell.key}` };
    const list = cell.options ?? (cell.type === "pass_fail" ? [["PASS", "Đạt"], ["FAIL", "Không đạt"]] : null);
    if (list && cell.widget === "buttons") return choice(list, cell.value, { ...props, "aria-label": cell.label });
    if (cell.options) return select([["", "— Chọn —"], ...cell.options], cell.value, props);
    if (cell.type === "pass_fail") return select([["", "— Chưa chọn —"], ["PASS", "Đạt"], ["FAIL", "Không đạt"]], cell.value, props);
    if (cell.type === "date") return dateBox(cell.value, props);
    if (cell.type === "time") return h("input", { ...props, type: "time", value: cell.value });
    if (cell.widget === "textarea" || cell.type === "longtext" || cell.key === "note") return h("textarea", { ...props, rows: "2" }, cell.value);
    const number = ["decimal", "int"].includes(cell.type);
    return h("input", { ...props, type: "text", value: cell.value, ...(number ? { inputmode: "decimal" } : {}) });
  };
  // Các mục Database luôn đòi khi nộp, kể cả khi biểu mẫu không đánh dấu bắt buộc.
  const must = (cell) => cell.star || (cell.group === "fields" && [...(page.lots ? [] : ["received_qty", "qty_uom", "lot_no"]), "factory", "package", "supplier_org", "received_date", "inspection_date"].includes(cell.key));
  const cellBox = (cell) => {
    const beside = cell.unit && cell.view?.unit !== "label";
    const label = `${cell.label}${cell.unit && !beside ? ` (${cell.unit})` : ""}${must(cell) && !cell.ro ? " *" : ""}`;
    const unit = beside ? h("span", { class: "un" }, cell.unit) : null;
    const input = cell.ro ? h("b", {}, cell.text || "—") : control(cell);
    const node = h(cell.ro || input.classList.contains("seg") ? "div" : "label", { class: `field ${frame(cell)}${unit ? " has-un" : ""}${cell.ro ? (page.flags.editable ? " auto" : "") : must(cell) ? " need" : ""}` }, h("span", {}, label), unit ? h("span", { class: "ctl" }, input, unit) : input, [cell.view?.help, cell.hint].filter(Boolean).map((t) => h("small", {}, t)));
    return cell.view?.br ? [h("i", { class: "br" }), node] : node;
  };
  // Nhóm “đóng sẵn” vẫn mở khi còn ô bắt buộc chưa nhập.
  const groups = () => page.groups.filter((g) => g.cells?.length).map((g) => {
    const body = h("div", { class: "fl" }, g.cells.map(cellBox));
    if (g.view?.fixed) return h("section", { class: "card" }, h("h2", {}, g.title), body);
    const lost = page.flags.editable ? g.cells.filter((c) => !c.ro && must(c) && !c.value).length : 0;
    return h("details", { class: "card sec", open: folded[g.key] ?? (!g.view?.closed || lost > 0) }, h("summary", { onclick: (e) => { folded[g.key] = !e.currentTarget.parentNode.open; } }, h("h2", {}, g.title)), body);
  });

  const autoLot = (iso) => (iso ? iso.slice(8, 10) + iso.slice(5, 7) + iso.slice(2, 4) : "—");
  const lotRow = (l = {}) => {
    const auto = h("output", {}, autoLot(l.pd));
    const { nsx, ml } = page.lots;
    const date = (key, label, need, after) => h("td", { class: need ? "need" : "" }, dateBox(l[key], { data: { l: key }, "aria-label": label, oninput: (e) => { after?.(e.target.value); changed(); } }));
    const cell = (key, props, need) => h("td", { class: need ? "need" : "" }, h("input", { data: { l: key }, oninput: changed, value: l[key] ?? "", "aria-label": key, ...props }));
    const tr = h("tr", { data: { lot: l.id ?? "" } }, date("pd", "Ngày sản xuất", nsx, (text) => { auto.textContent = autoLot(isoOf(text)); }), h("td", { class: "auto" }, auto),
      cell("ml", { type: "text", maxlength: "100" }, ml), cell("qty", { type: "text", inputmode: "decimal", class: "num" }, true), h("td", { class: "need" }, select([["", "—"], ...(page.lots.uoms ?? [])], l.uom ?? "", { data: { l: "uom" }, oninput: changed, "aria-label": "Đơn vị" })), date("exp", "Hạn sử dụng", false),
      h("td", {}, h("button", { type: "button", class: "plain small", "aria-label": "Xóa dòng lô", onclick: () => { if (tr.dataset.lot) gone.push(tr.dataset.lot); tr.remove(); changed(); } }, "✕")));
    return tr;
  };
  const lots = () => {
    if (!page.lots) return null;
    const l = page.lots;
    const head = [`Ngày sản xuất${l.nsx ? " *" : ""}`, "Số lô tự động", `Số lô nhà sản xuất${l.ml ? " *" : ""}`, "Số lượng *", "Đơn vị *", "Hạn sử dụng"];
    const body = page.flags.editable
      ? (l.rows.length ? l.rows : [{ uom: page.qty_uom, qty: page.received_qty }]).map(lotRow)
      : l.rows.map((r) => h("tr", {}, h("td", {}, day(r.pd) || "—"), h("td", {}, r.auto ?? "—"), h("td", {}, r.ml ?? "—"), h("td", { class: "num" }, r.qty ?? "—"), h("td", {}, r.uom_name ?? "—"), h("td", {}, day(r.exp) || "—")));
    const view = table(page.flags.editable ? [...head, ""] : head, body, "lots");
    return h("section", { class: "card" }, h("h2", {}, "Thông tin lô sản xuất"), h("p", { class: "count" }, `Tổng số lô ${l.rows.length} · Tổng số lượng ${l.totals}`),
      l.rows.length > 1 ? h("p", { class: "help" }, "Kiểm tra gộp: một kế hoạch lấy mẫu và một kết luận cho cả phiếu, không xác định lô của từng mẫu.") : null, view,
      page.flags.editable ? h("button", { type: "button", class: "plain small", onclick: () => view.querySelector("tbody").append(lotRow({ uom: page.qty_uom })) }, "+ Thêm lô") : null);
  };

  const setPF = (b, value) => {
    b.dataset.pf = value;
    b.textContent = PF_SHOW[value] ?? "·";
  };
  const write = (el, raw, i) => {
    const text = raw.trim();
    const na = /^n\/?a$/i.test(text);
    if (na && !i.na_ok) return;
    if (i.type === "NUMERIC") el.value = na ? "N/A" : text;
    else {
      const value = text === "" ? "" : PF[text.toUpperCase()];
      if (value !== undefined) setPF(el, value);
    }
  };
  const move = (el, row, col) => {
    const rows = [...main.querySelectorAll("tr[data-ind]")];
    const y = rows.indexOf(el.closest("tr"));
    const cells = [...rows[y].querySelectorAll("[data-g=samples]")];
    const x = cells.indexOf(el);
    if (row) for (let k = y + row; rows[k]; k += row) {
      const next = [...rows[k].querySelectorAll("[data-g=samples]")];
      if (next.length) return next[Math.min(x, next.length - 1)].focus();
    }
    if (col) (cells[x + col] ?? (col > 0 ? rows.slice(y + 1) : rows.slice(0, y).reverse()).map((r) => [...r.querySelectorAll("[data-g=samples]")]).find((c) => c.length)?.at(col > 0 ? 0 : -1))?.focus();
  };
  const keys = (event, i) => {
    const el = event.currentTarget;
    const go = { ArrowUp: [-1, 0], ArrowDown: [1, 0], Enter: [0, 1] }[event.key] ?? (i.type !== "NUMERIC" && { ArrowLeft: [0, -1], ArrowRight: [0, 1] }[event.key]);
    if (go) { event.preventDefault(); return move(el, ...go); }
    if (i.type === "NUMERIC" || event.ctrlKey || event.metaKey || event.altKey) return;
    const value = ["Delete", "Backspace"].includes(event.key) ? "" : { "đ": "PASS", d: "PASS", k: "FAIL", n: "N/A" }[event.key.toLowerCase()];
    if (value === undefined || (value === "N/A" && !i.na_ok)) return;
    event.preventDefault();
    setPF(el, value);
    changed();
  };
  const paste = (event) => {
    const text = event.clipboardData.getData("text").replace(/\r/g, "").replace(/\n$/, "");
    if (!/[\t\n]/.test(text)) return;
    event.preventDefault();
    const rows = [...main.querySelectorAll("tr[data-ind]")];
    const grid = text.split("\n").map((line) => line.split("\t"));
    const start = event.currentTarget;
    const y = rows.indexOf(start.closest("tr"));
    const x = [...rows[y].querySelectorAll("[data-g=samples]")].indexOf(start);
    const down = grid.every((line) => line.length === 1); // một cột: dán theo thứ tự mẫu của chỉ tiêu đang đứng
    let lost = 0;
    (down ? [grid.map((line) => line[0])] : grid).forEach((line, dy) => {
      const cells = [...(rows[y + dy]?.querySelectorAll("[data-g=samples]") ?? [])];
      line.forEach((value, dx) => {
        if (cells[x + dx]) write(cells[x + dx], value, page.samples.find((s) => String(s.id) === rows[y + dy].dataset.ind));
        else if (value.trim()) lost += 1;
      });
    });
    if (lost) say(`${lost} giá trị dán vượt quá số mẫu nên không được ghi.`, true);
    changed();
  };
  const sampleCell = (i, [no, value, judge]) => {
    if (!i.editable) return h("span", { class: `cell j-${judge ?? ""}`, title: `Mẫu ${no}` }, i.type === "NUMERIC" ? value || "—" : PF_SHOW[value] ?? (value || "—"));
    const data = { g: "samples", k: String(i.id), n: String(no) };
    const common = { data, onkeydown: (e) => keys(e, i), onpaste: paste, "aria-label": `${i.name}, mẫu ${no}` };
    if (i.type === "NUMERIC") return h("input", { ...common, class: `cell j-${judge ?? ""}`, type: "text", inputmode: "decimal", value, oninput: (e) => { e.target.classList.toggle("oor", outside(e.target.value.trim(), i.limits)); changed(); } });
    const b = h("button", { ...common, type: "button", class: `cell j-${judge ?? ""}`, onclick: () => {
      const cycle = ["", "PASS", "FAIL", ...(i.na_ok ? ["N/A"] : [])];
      setPF(b, cycle[(cycle.indexOf(b.dataset.pf) + 1) % cycle.length]);
      changed();
    } });
    setPF(b, value);
    return b;
  };
  const verdict = (i) => {
    const a = page.indicators.find((x) => x.id === i.id) ?? {};
    return [h("b", { class: `res r-${a.result}` }, RESULT[a.result] ?? a.result ?? ""), a.defects !== null && a.defects !== undefined && a.n ? h("small", {}, `Lỗi ${a.defects}/${a.n}`) : null, a.note ? h("small", {}, a.note) : null];
  };
  const samples = () => {
    if (!page.samples.length) return h("p", { class: "empty" }, "Chưa có chỉ tiêu: phiếu chưa chọn được tiêu chuẩn.");
    return h("div", { class: "scroll" }, h("table", { class: `samples d-${page.form.view?.density || "normal"}` }, h("thead", {}, h("tr", {}, ["Chỉ tiêu", "Yêu cầu", "Lấy mẫu", "Kết quả từng mẫu", "Đánh giá"].map((t) => h("th", {}, t)))), h("tbody", {}, page.samples.map((i) => {
      const a = page.indicators.find((x) => x.id === i.id) ?? {};
      const plan = [a.n ? `n = ${a.n}${i.sample_unit ? ` ${i.sample_unit}` : ""}` : "—", a.ac !== null && a.ac !== undefined ? `Ac ${a.ac} / Re ${a.re}` : null, i.aql ? `AQL ${i.aql}${i.letter ? `, mã ${i.letter}` : ""}` : null, i.accept_rule === "ALL" ? "Mọi mẫu phải đạt" : null];
      return h("tr", { data: { ind: String(i.id) } }, h("td", {}, h("b", {}, i.name), i.unit ? ` (${i.unit})` : null, i.method ? h("small", {}, i.method) : null), h("td", {}, i.limits?.text ?? "—"), h("td", {}, plan.filter(Boolean).map((t) => h("small", {}, t))),
        h("td", {}, h("div", { class: "cells" }, i.cells.map((c) => sampleCell(i, c)), i.editable && i.type !== "NUMERIC" ? h("button", { type: "button", class: "plain small", onclick: (e) => {
          for (const b of e.target.closest("tr").querySelectorAll("[data-pf='']")) setPF(b, "PASS");
          changed();
        } }, "Điền Đạt") : null)), h("td", { class: "verdict" }, verdict(i)));
    }))));
  };

  const conditions = () => page.conditions.length ? h("section", { class: "card" }, h("h2", {}, "Điều kiện kiểm tra"), h("div", { class: "fields" }, page.conditions.map((c) => {
    const note = c.standard && c.standard !== c.label ? c.standard : null;
    return page.flags.editable
      ? field(`${c.label} *`, select([["", "— Chưa chọn —"], ["PASS", "Đạt"], ["FAIL", "Không đạt"], ...(c.na_ok ? [["NA", "N/A"]] : [])], c.result === "INCOMPLETE" ? "" : c.result, { data: { g: "conds", k: c.code }, oninput: changed }), note)
      : h("div", { class: "field" }, h("span", {}, c.label), h("b", { class: `res r-${c.result}` }, RESULT[c.result] ?? c.result), note ? h("small", {}, note) : null);
  }))) : null;

  const conclusionState = h("div", { class: "help" });
  // Các kết luận được phép chọn đổi theo kết quả vừa tính.
  const finalOptions = (value) => {
    const list = [["", "— Chưa kết luận —"], ...(page.conclusion.allowed ?? []).map((k) => [k, CONCLUSION[k]])];
    if (value && !list.some(([k]) => k === value)) list.push([value, `${CONCLUSION[value]} (không còn phù hợp)`]);
    return list;
  };
  const paintConclusion = () => {
    const c = page.conclusion ?? {};
    const pick = main.querySelector("[data-c=final]");
    if (pick) {
      const value = pick.value;
      const list = finalOptions(value);
      if (String(list.map(([, t]) => t)) !== String([...pick.options].map((o) => o.text))) {
        pick.replaceChildren(...list.map(([v, t]) => h("option", { value: v }, t)));
        pick.value = value;
      }
    }
    conclusionState.replaceChildren(h("p", {}, "Kết quả chung: ", h("b", { class: `res r-${c.overall}` }, c.overall_name ?? "—"), c.suggested ? ` · Gợi ý: ${CONCLUSION[c.suggested] ?? c.suggested}` : ""), c.note ? h("p", {}, c.note) : "",
      c.wrong ? h("p", { class: "bad" }, "Kết luận đang chọn không còn phù hợp với kết quả. Hãy chọn lại.") : c.stale ? h("p", { class: "bad" }, "Kết quả đã thay đổi sau khi chọn kết luận. ", page.flags.editable ? button("Xác nhận lại kết luận", async () => { basis = page.conclusion.now; await save(); }, { class: "small" }) : "Hãy chọn lại.") : "");
  };
  const conclusion = () => {
    const c = page.conclusion;
    const d = page.decision;
    paintConclusion();
    if (trial) return h("div", {}, conclusionState, h("p", { class: "help" }, "Chọn kết luận và ba cấp xác nhận chỉ có trên phiếu thật."));
    if (!c) return null;
    if (!page.flags.editable) {
      const v = { ...(d?.draft ?? {}), ...Object.fromEntries(Object.entries(d ?? {}).filter(([, x]) => x !== null)) };
      const rows = [["Kết luận", d?.final_name ?? (v.final && `${CONCLUSION[v.final]} (chưa nộp)`) ?? "Chưa có"], ["Lý do", v.reason], ["Điều kiện chấp nhận", v.acceptance_conditions], ["Số lượng chấp nhận", v.accepted_qty && `${v.accepted_qty} / ${v.total ?? ""}`], ["Số lượng không chấp nhận", v.rejected_qty], ["Phạm vi chấp nhận", v.partial_scope], ["Điều kiện sử dụng", v.use_conditions], ["Người kết luận", d?.by]];
      return h("div", {}, conclusionState, h("dl", {}, rows.filter(([, x]) => x).map(([k, x]) => [h("dt", {}, k), h("dd", {}, x)])));
    }
    const draft = d?.draft ?? {};
    basis = draft.basis ?? "";
    const area = (key, label, input = h("textarea", { rows: "2", maxlength: "2000" }, draft[key] ?? "")) => {
      input.dataset.c = key;
      input.addEventListener("input", changed);
      return field(label, input);
    };
    const parts = {
      CONDITIONAL: [area("acceptance_conditions", "Điều kiện chấp nhận *")],
      PARTIAL: [area("accepted_qty", `Số lượng chấp nhận * (trong ${d?.total ?? page.received_qty ?? "—"})`, h("input", { type: "text", inputmode: "decimal", value: draft.accepted_qty ?? "" })), area("partial_scope", "Phạm vi chấp nhận *"), area("use_conditions", "Điều kiện sử dụng *")],
    };
    const reason = area("reason", "Lý do");
    const show = (v) => {
      Object.entries(parts).forEach(([k, list]) => list.forEach((el) => (el.hidden = k !== v)));
      const need = Boolean(v) && v !== "ACCEPT"; // chỉ kết luận Đạt mới không cần lý do
      reason.classList.toggle("need", need);
      reason.firstChild.textContent = need ? "Lý do *" : "Lý do";
    };
    const pick = select(finalOptions(draft.final), draft.final ?? "", { data: { c: "final" }, onchange: async () => {
      show(pick.value);
      // Lưu số liệu trước, rồi mới gắn kết luận vào đúng kết quả vừa tính.
      holdConclusion = JSON.parse(saved).conclusion ?? null;
      const good = await flush().catch(() => false);
      holdConclusion = null;
      if (!good) return;
      basis = page.conclusion.now;
      changed();
    } });
    show(draft.final);
    return h("div", {}, conclusionState, h("div", { class: "fields" }, field("Kết luận của người kiểm tra *", pick), reason, parts.CONDITIONAL, parts.PARTIAL));
  };

  const confirms = () => page.confirms.length
    ? table(["Cấp", "Người xác nhận", "Thời gian", "Nhận xét"], page.confirms.map((c) => h("tr", { class: c.now ? "" : "old" }, h("td", {}, `${LEVEL[c.level]}${c.round > 1 || !c.now ? ` (lượt ${c.round})` : ""}`), h("td", {}, c.name), h("td", {}, time(c.at)), h("td", {}, c.comment ?? "—"))))
    : h("p", { class: "help" }, "Chưa có xác nhận nào.");

  const step = async (name, title, { text, required, messages = [], label, kind }) => {
    if (!(await flush())) return say("Phiếu chưa lưu được nên chưa thực hiện thao tác này.", true);
    const seen = String(page.row_version);
    const reply = await ask({ title, messages, text, required, choices: [["ok", label, kind]] });
    if (!reply) return;
    try {
      const answer = await call(db, "qaf_record_step", { p_id: id, p_step: name, p: { [required ? "reason" : "comment"]: reply.text, seen } });
      say(`${answer.record}: ${answer.status_name}.`);
      if (String(answer.id) !== String(id)) location.hash = `#/record/${answer.id}`;
      else await reload();
    } catch (error) {
      if (error.status === 0) {
        await reload().catch(() => {});
        throw new Error(`Mất kết nối khi gửi. Trạng thái hiện tại của phiếu: ${page.status_name}. Hãy xem lại trước khi bấm tiếp.`);
      }
      throw error;
    }
  };
  // Tệp ghi đúng những gì đã lưu, nên lưu trước rồi mới xuất.
  const exportFile = async (format) => {
    if (!(await flush())) return say("Phiếu chưa lưu được nên chưa xuất tệp.", true);
    setStatus("Đang tạo tệp…");
    try {
      const { download } = await import("./export.js");
      say(`Đã tạo tệp ${await download(id, format)}. Xem trong thư mục tải về của máy.`);
    } finally {
      setStatus("");
    }
  };
  const actions = () => {
    const f = page.flags;
    const final = page.decision?.final_name ?? CONCLUSION[page.conclusion?.final] ?? "—";
    const comment = "Nhận xét (không bắt buộc)";
    const A = [
      [f.can_submit, "Nộp phiếu", () => step("SUBMIT", "Nộp phiếu (xác nhận cấp 1)", { text: comment, messages: ["Nộp xong phiếu bị khóa sửa.", `Kết luận: ${CONCLUSION[main.querySelector("[data-c=final]")?.value] ?? "chưa chọn"}`], label: "Nộp phiếu" })],
      [f.can_check, "Xác nhận giám sát", () => step("CHECK", "Xác nhận giám sát (cấp 2)", { text: comment, messages: [`Kết luận của người nhập: ${final}.`], label: "Xác nhận" })],
      [f.can_approve, "Phê duyệt", () => step("APPROVE", "Phê duyệt và khóa phiếu (cấp 3)", { text: comment, messages: [`Phê duyệt phiếu ${page.record} với kết luận “${final}”? Phiếu sẽ bị khóa.`], label: "Phê duyệt" })],
      [f.can_return, "Trả lại…", () => step("RETURN", "Trả lại người lập", { text: "Lý do trả lại", required: true, label: "Trả lại" }), "plain"],
      [f.can_restd, "Đổi tiêu chuẩn…", async () => { if (await flush()) location.hash = `#/record/${id}/restandard`; }, "plain"],
      [f.can_reopen, "Mở lại…", () => step("REOPEN", "Mở lại phiếu (tạo Revision mới)", { text: "Lý do mở lại", required: true, messages: ["Bản đã phê duyệt giữ nguyên cho đến khi Revision mới được duyệt. Phải đi lại đủ ba cấp."], label: "Mở lại" }), "plain"],
      [f.can_cancel, "Hủy phiếu…", () => step("CANCEL", "Hủy phiếu", { text: "Lý do hủy", required: true, messages: ["Mã phiếu không được dùng lại."], label: "Hủy phiếu này" }), "plain"],
    ];
    return A.filter(([can]) => can).map(([, label, work, cls]) => button(label, work, { class: cls ?? "" }));
  };

  // Hỏi Database lúc mở ra, vì tự lưu không tải lại cả trang.
  const stopList = () => {
    const list = h("ul");
    const show = (stop) => fill(list, stop.length ? stop.map((s) => h("li", {}, s)) : h("li", {}, "Không còn việc nào, có thể nộp."));
    return h("details", { class: "stop", ontoggle: async (event) => {
      if (!event.target.open) return;
      show(["Đang kiểm tra…"]);
      if (!(await flush())) return show(["Phiếu chưa lưu được."]);
      show((await call(db, "qaf_record", { p_id: id }).catch((error) => ({ stop: [error.message] }))).stop);
    } }, h("summary", {}, "Việc còn lại trước khi nộp"), list);
  };

  // Vẽ lại phần kết quả sau khi lưu, không đụng ô đang gõ.
  const paint = () => {
    for (const i of page.samples) {
      const row = main.querySelector(`tr[data-ind="${i.id}"]`);
      if (!row) continue;
      const judges = page.indicators.find((x) => x.id === i.id)?.judge ?? "";
      [...row.querySelectorAll(".cell")].forEach((el, n) => {
        el.classList.remove("j-PASS", "j-FAIL", "oor");
        if (judges[n] === "P") el.classList.add("j-PASS");
        if (judges[n] === "F") el.classList.add("j-FAIL");
      });
      row.querySelector(".verdict").replaceChildren(...verdict(i).filter(Boolean));
    }
    paintConclusion();
  };
  const notices = () => {
    const w = [...page.notes, ...page.warnings];
    if (elsewhere.length) w.push(`Database còn lại đã có phiếu khác cùng đối tượng, nhà cung cấp và lô: ${elsewhere.join(", ")}`);
    return [
      page.reopen_reason ? h("p", { class: "note" }, h("b", {}, "Lý do mở lại: "), page.reopen_reason) : null,
      page.returned ? h("p", { class: "note bad" }, h("b", {}, `Bị trả lại bởi ${page.returned.name}, ${time(page.returned.at)}: `), page.returned.reason) : null,
      page.std_misfit ? h("p", { class: "note bad" }, page.std_misfit) : null,
      page.std_notice ? h("p", { class: "note" }, `${page.std_notice} Phiếu vẫn giữ tiêu chuẩn đã chọn. `, page.flags.editable && !trial && page.rev === 1 ? button("Dùng tiêu chuẩn hiện hành", async () => {
        if (!(await flush())) return;
        const p = { ...collect(), row_version: page.row_version, save_id: crypto.randomUUID(), session, refresh: true };
        const go = () => call(db, "qaf_record_save", { p_id: id, p });
        await go().catch(async (error) => {
          if (error.code !== "NEED_CONFIRM") throw error;
          const reply = await ask({ title: "Dùng tiêu chuẩn hiện hành", messages: error.details.messages, choices: [["keep", "Đồng ý và đánh giá lại"]] });
          if (!reply) return null;
          p.confirm = "keep";
          return go();
        });
        await reload();
      }, { class: "small" }) : null) : null,
      w.map((text) => h("p", { class: "note" }, `⚠ ${text}`)),
    ];
  };

  const render = () => {
    const at = document.activeElement;
    const mark = at?.closest?.("main") && (at.id ? `#${CSS.escape(at.id)}` : at.dataset.g ? `[data-g="${at.dataset.g}"][data-k="${at.dataset.k}"]${at.dataset.n ? `[data-n="${at.dataset.n}"]` : ""}` : at.dataset.c ? `[data-c="${at.dataset.c}"]` : null);
    const y = scrollY;
    gone = [];
    const std = page.std;
    const units = page.units.length ? h("div", { class: "fields" }, page.units.map((u) => field(u.unit ? `Số ${u.unit} có trong lô${page.qty_uom && page.received_qty ? " *" : " (nếu lô tính theo đơn vị khác)"}` : "Số đơn vị có thể lấy mẫu trong lô (nếu biết)", h("input", { type: "text", inputmode: "decimal", value: u.value ?? "", data: { g: "units", k: String(u.key) }, oninput: changed }), `Kế hoạch cần nhiều nhất ${u.n} mẫu.`))) : null;
    fill(main, [
      trial ? h("header", { class: "card head" }, h("div", {}, h("h1", {}, `Nhập thử: ${page.form.code} — ${page.form.title}`), h("p", {}, `Biểu mẫu phiên bản ${page.form.version} · Không tạo phiếu, không lưu gì.`)), trial.bare ? null : h("nav", { class: "buttons" }, h("a", { href: `#/forms/${id}/trial`, class: "btn plain small" }, "Chọn đối tượng khác"), h("a", { href: `#/forms/${id}/look`, class: "btn plain small" }, "Xem bố cục"), h("a", { href: `#/forms/${id}`, class: "btn plain small" }, "Về biểu mẫu")))
      : h("header", { class: "card head" }, h("div", {}, h("h1", {}, `${page.form.code} — ${page.form.title}`), h("p", {}, h("b", {}, page.record), ` · Biểu mẫu phiên bản ${page.form.version} · Lập bởi ${page.author} · ${page.db} `, badge(page.status, page.status_name))),
        h("nav", { class: "buttons" }, h("a", { href: `#/record/${id}/history`, class: "btn plain small" }, "Lịch sử và Revision"), button("Xuất Excel", () => exportFile("xlsx"), { class: "plain small" }), button("Xuất PDF", () => exportFile("pdf"), { class: "plain small" }), page.revisions.length > 1 ? page.revisions.filter((r) => String(r.id) !== String(id)).map((r) => h("a", { href: `#/record/${r.id}`, class: "btn plain small" }, `${rev(r.rev)}: ${r.status_name}`)) : null, removeButton("record", id, () => { open?.close(); open = null; location.hash = "#/records"; }))),
      page.data_use === "UAT" ? h("p", { class: "note" }, "Phiếu UAT, không dùng để quyết định lô hàng chính thức.") : null,
      page.flags.editable ? h("p", { class: "help" }, h("span", { class: "key need" }, "Vàng nhạt, có *"), " bắt buộc nhập trước khi nộp · ", h("span", { class: "key" }, "Trắng"), " không bắt buộc · ", h("span", { class: "key auto" }, "Xám"), " hệ thống tự điền") : null,
      trial && page.errors.length ? h("div", { class: "note bad", role: "alert" }, h("b", {}, "Cần sửa:"), h("ul", {}, page.errors.map((t) => h("li", {}, t)))) : null, notices(), groups(), lots(),
      h("section", { class: "card" }, h("h2", {}, "Kết quả kiểm tra"), h("p", { class: std ? "" : "bad" }, std ? ["Tiêu chuẩn: ", h("b", {}, std.label), ` — ${std.name}, hiệu lực từ ${day(std.from)}${std.to ? ` đến ${day(std.to)}` : ""}. Nguồn: ${std.source ?? "—"}`] : page.std_state === "CONFLICT" ? "Có nhiều tiêu chuẩn cùng khớp lô này (xung đột)." : "Chưa có tiêu chuẩn áp dụng cho lô này."), units, samples(),
        page.flags.editable && page.samples.length ? h("p", { class: "help" }, "Enter: mẫu kế tiếp. Mũi tên: di chuyển. Đ: Đạt, K: Không đạt, N: N/A, Delete: xóa. Có thể dán nhiều ô từ Excel.") : null),
      conditions(),
      h("section", { class: "card" }, h("h2", {}, "Kết luận, ghi chú và xác nhận"), conclusion(), page.groups.some((g) => g.cells?.some((c) => c.key === "note")) ? null : page.flags.editable ? field("Ghi chú của phiếu", control({ group: "fields", key: "note", value: page.note })) : h("p", {}, "Ghi chú: ", page.note || "—"), trial ? null : [h("h3", {}, "Xác nhận điện tử 3 cấp"), confirms()]),
      trial ? h("footer", { class: "bar" }, button("Tính thử", compute), status, h("span", { class: "help" }, "Không lưu dữ liệu."))
      : h("footer", { class: "bar" }, page.flags.editable ? button("Lưu", async () => { halted = ""; if (await flush()) setStatus(`Đã lưu lúc ${time(page.saved_at)}.`); }) : null, actions(), button("Tải lại", async () => { pending = null; clearTimeout(timer); await reload(); setStatus(""); }, { class: "plain" }), status, page.why ? h("span", { class: "help" }, page.why) : null,
        page.flags.can_submit ? stopList() : null),
    ]);
    if (page.flags.editable) saved = JSON.stringify(collect());
    if (mark) main.querySelector(mark)?.focus({ preventScroll: true });
    scrollTo(0, y);
  };
  async function reload() {
    page = await call(db, "qaf_record", { p_id: id });
    halted = "";
    render();
    if (page.same_lot) {
      const mine = page;
      call(other(db), "qaf_same_lot", { p: page.same_lot }).then((found) => {
        if (mine !== page || !found?.length || String(found) === String(elsewhere)) return;
        elsewhere = found;
        main.querySelector("header").after(h("p", { class: "note" }, `⚠ Database còn lại đã có phiếu khác cùng đối tượng, nhà cung cấp và lô: ${found.join(", ")}`));
      }).catch(() => {});
    }
  }

  // Ô nhập sai không có trong câu trả lời: đặt lại đúng chữ vừa gõ để người dùng sửa, không phải gõ lại.
  const keepTyped = (sent) => {
    if (page.errors.length) {
      for (const cell of page.groups.flatMap((g) => g.cells ?? [])) if (!cell.ro && sent[cell.group]?.[cell.key] !== undefined) cell.value = sent[cell.group][cell.key];
      for (const u of page.units) u.value = sent.units[u.key] ?? u.value;
      if (page.lots) page.lots.rows = sent.lots.rows;
    }
    for (const i of page.samples) for (const c of i.cells) c[1] ||= sent.samples[i.id]?.[c[0]] ?? "";
  };
  async function compute() {
    const sent = page ? collect() : { fields: trial.fields };
    setStatus("Đang tính…");
    try {
      const answer = await call(db, "qaf_form_trial", { p: { id, ...sent } });
      const again = Boolean(page);
      page = answer;
      if (again) keepTyped(sent);
      render();
      for (const [k, n] of page.wrong) main.querySelector(`[data-g=samples][data-k="${k}"][data-n="${n}"]`)?.classList.add("oor");
      setStatus(page.errors.length ? `Còn ${page.errors.length} chỗ cần sửa, xem đầu trang.` : again ? "Đã tính xong." : "", page.errors.length > 0);
    } catch (error) {
      if (!page) throw error;
      setStatus(lines(error).join(" "), true);
    }
  }
  if (trial) return compute();

  const hide = () => { if (document.visibilityState === "hidden" && dirty() && !halted) save(true).catch(() => {}); };
  document.addEventListener("visibilitychange", hide);
  const here = { dirty, flush: async () => (dirty() ? (await flush()) && !dirty() : true), close: () => { clearTimeout(timer); document.removeEventListener("visibilitychange", hide); }, id,
    // Người khác vừa đổi phiếu này: báo ngay, không đợi tới lúc lưu.
    changedTo: (version, name) => {
      if (version === null || version === page.row_version || running && dirty()) return;
      const text = `Phiếu vừa được thay đổi ở nơi khác (${name}). Bấm Tải lại để xem.`;
      if (page.flags.editable) { halted = text; clearTimeout(timer); }
      setStatus(text, true);
    } };
  await currentToken();
  await reload();
  open = here;
}
export const openRecord = () => open;

// ------------------------------------------------------------------ đổi tiêu chuẩn
export async function restandardPage(main, id) {
  const db = dbOf(id);
  const v = await call(db, "qaf_restandard_preview", { p_id: id });
  const reason = h("textarea", { rows: "3", maxlength: "1000", required: true });
  fill(main, h("h1", {}, "Đổi tiêu chuẩn của phiếu mở lại"), h("p", {}, "Từ ", h("b", {}, v.old ?? "—"), " sang ", h("b", {}, v.new)), h("p", { class: "help" }, "Bản xem trước, chưa thay đổi gì. Bản đã phê duyệt trước đó giữ nguyên tiêu chuẩn của nó."),
    v.head.length ? table(["Nội dung", "Tiêu chuẩn cũ", "Tiêu chuẩn mới"], v.head.map((r) => h("tr", {}, r.map((x) => h("td", {}, x ?? "—"))))) : null,
    table(["Chỉ tiêu", "Thay đổi", "Khác nhau", "Mẫu đã nhập", "Bị bỏ", "Cần nhập", "Kết quả cũ", "Kết quả mới"], v.rows.map((r) => h("tr", { class: r.dropped ? "warn" : "" }, h("td", {}, r.name), h("td", {}, r.kind), h("td", {}, r.diff.map(([k, a, b]) => h("small", {}, `${k}: ${a ?? "—"} → ${b ?? "—"}`))), h("td", { class: "num" }, String(r.typed)), h("td", { class: "num" }, r.dropped ? `${r.dropped} (${r.why})` : "0"), h("td", { class: "num" }, String(r.need ?? 0)), h("td", {}, r.was), h("td", {}, r.now)))),
    v.conds.length ? h("p", {}, `Điều kiện phải chọn lại: ${v.conds.join(", ")}.`) : null, field("Lý do đổi tiêu chuẩn *", reason),
    h("p", { class: "buttons" }, button("Đổi tiêu chuẩn và đánh giá lại", async () => {
      const done = await call(db, "qaf_restandard", { p_id: id, p_reason: reason.value, p_mark: v.mark });
      say(`Đã đổi tiêu chuẩn và đánh giá lại. Bỏ ${done.dropped} kết quả không còn phù hợp; còn ${done.need} mẫu cần nhập. Phiếu phải đi lại đủ ba cấp xác nhận.`);
      location.hash = `#/record/${id}`;
    }), h("a", { href: `#/record/${id}`, class: "btn plain" }, "Không đổi")));
}

// ------------------------------------------------------------------ lịch sử
const PART = {
  status: "Trạng thái", standard: "Tiêu chuẩn", factory: "Nhà máy", package: "Đối tượng", reason: "Lý do", effects: "Kết quả bị bỏ", from: "Từ bản", by: "Thay bởi", std_state: "Tình trạng tiêu chuẩn", format: "Loại tệp", form_version: "Phiên bản biểu mẫu",
  "fields.received_date": "Ngày nhận", "fields.received_time": "Giờ nhận", "fields.inspection_date": "Ngày kiểm tra", "fields.production_date": "Ngày sản xuất", "fields.received_qty": "Số lượng", "fields.qty_uom": "Đơn vị", "fields.supplier_org": "Nhà cung cấp",
  "fields.manufacturer_org": "Nhà sản xuất", "fields.lot_no": "Số lô", "fields.container_no": "Số container", "fields.coa_no": "Số COA", "fields.coa_issue_date": "Ngày COA", "fields.note": "Ghi chú", "fields.factory": "Nhà máy", "fields.package": "Đối tượng",
  "conclusion.final": "Kết luận", "conclusion.reason": "Lý do kết luận", "conclusion.suggested": "Gợi ý kết luận", "conclusion.acceptance_conditions": "Điều kiện chấp nhận", "conclusion.accepted_qty": "Số lượng chấp nhận", "conclusion.partial_scope": "Phạm vi chấp nhận", "conclusion.use_conditions": "Điều kiện sử dụng",
};
const LOT = { production_date: "ngày sản xuất", auto_lot: "số lô tự động", manufacturer_lot: "số lô nhà sản xuất", qty: "số lượng", uom: "đơn vị", expiry_date: "hạn sử dụng" };
const VALUE = { ...STATUS, ...RESULT, ...CONCLUSION, EMPTY: "trống", "N/A": "N/A", OK: "Đã chọn", MISSING: "Chưa có", CONFLICT: "Xung đột", "export xlsx": "Excel", "export pdf": "PDF" };
// Tên dễ đọc cho một mục trong nhật ký; mục chỉ máy cần thì trả về rỗng.
export function partName(key, names) {
  if (PART[key]) return PART[key];
  const [group, a, b, c] = key.split(".");
  if (group === "indicators" && b === "samples") return `${names[a] ?? a}, mẫu ${c}`;
  if (group === "indicators" && b === "result") return `${names[a] ?? a}, đánh giá`;
  if (group === "lots" && LOT[b]) return `Lô ${a}, ${LOT[b]}`;
  if (group === "conditions" || group === "conds") return `Điều kiện ${a}`;
  if (group === "extra") return a;
  return "";
}
const plain = (v) => (Array.isArray(v) ? v.map(plain).join(", ") : typeof v === "string" ? VALUE[v] ?? (/^\d{4}-\d\d-\d\d$/.test(v) ? day(v) : /^\d{4}-\d\d-\d\dT\d\d:\d\d/.test(v) ? time(v) : v) : words(v));
const ACTION = { CREATE: "Lập phiếu", UPDATE: "Sửa", AUTOSAVE: "Tự lưu", STATUS: "Chuyển trạng thái", REOPEN: "Mở lại", STANDARD_CHANGE: "Đổi tiêu chuẩn", TYPING: "Nhập liệu", EXPORT: "Xuất tệp", TRASH: "Xóa vào Thùng rác", RESTORE: "Khôi phục", IMPORT: "Nạp lại từ gói lưu trữ" };
const words = (v) => (v === null || v === undefined || v === "" ? "—" : typeof v === "object" ? JSON.stringify(v) : String(v));
export async function historyPage(main, id) {
  const v = await call(dbOf(id), "qaf_record_history", { p_id: id });
  const change = (a) => {
    const all = [...new Set([...Object.keys(a.before ?? {}), ...Object.keys(a.after ?? {})])];
    const shown = all.filter((k) => partName(k, v.names));
    const line = (k, name, say_) => h("small", {}, `${name}: ${a.before && k in a.before ? `${say_(a.before[k])} → ` : ""}${say_(a.after?.[k])}`);
    return [shown.map((k) => line(k, partName(k, v.names), plain)), all.length > shown.length ? h("details", {}, h("summary", { class: "help" }, "Chi tiết kỹ thuật"), all.map((k) => line(k, k, words))) : null];
  };
  const differ = Object.entries(v.versus_previous ?? {}).filter(([k]) => partName(k, v.names));
  fill(main, h("h1", {}, `Lịch sử của ${v.record}`), h("p", {}, h("a", { href: `#/record/${id}` }, "‹ Về phiếu")), h("h2", {}, "Trạng thái"),
    table(["Revision", "Từ", "Sang", "Người", "Thời gian", "Lý do"], v.steps.map((s) => h("tr", {}, h("td", {}, rev(s.rev)), h("td", {}, s.from ?? "—"), h("td", {}, s.to), h("td", {}, s.name), h("td", {}, time(s.at)), h("td", {}, s.reason ?? "—")))),
    h("h2", {}, "Xác nhận"), table(["Revision", "Lượt", "Cấp", "Người", "Thời gian", "Nhận xét"], v.confirms.map((c) => h("tr", {}, h("td", {}, rev(c.rev)), h("td", {}, String(c.round)), h("td", {}, LEVEL[c.level]), h("td", {}, c.name), h("td", {}, time(c.at)), h("td", {}, c.comment ?? "—")))),
    differ.length ? [h("h2", {}, "Khác Revision trước"), h("ul", {}, differ.map(([k, d]) => h("li", {}, `${partName(k, v.names)}: ${plain(d[0] ?? null)} → ${plain(d[1] ?? null)}`)))] : [],
    h("h2", {}, "Nhật ký thay đổi"), table(["Thời gian", "Người", "Việc", "Phiếu", "Nội dung"], v.audit.map((a) => h("tr", {}, h("td", {}, time(a.at)), h("td", {}, a.user), h("td", {}, ACTION[a.action] ?? a.action), h("td", {}, a.record), h("td", {}, change(a))))));
}

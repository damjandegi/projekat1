import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.1";
import { jsPDF } from "npm:jspdf@2.5.2";
import autoTable from "npm:jspdf-autotable@3.8.4";

const VENUE = "98df5fc5-8aa5-402f-9b7a-3615582819e0";
const MAILBOX = "damjandegi1@gmail.com";
const cors = { "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "content-type, x-cron-token", "Access-Control-Allow-Methods": "POST, OPTIONS" };
const clean = (v: unknown) => String(v ?? "—").normalize("NFD").replace(/[\u0300-\u036f]/g, "").replace(/[^\x20-\x7E]/g, "");
const money = (v: unknown) => Number(v || 0).toLocaleString("sr-RS", { minimumFractionDigits: 2, maximumFractionDigits: 2 }) + " RSD";

async function allRows(client: any, table: string, columns: string, makeQuery: (q: any) => any) {
  const rows: any[] = [];
  for (let from = 0; ; from += 500) {
    const { data, error } = await makeQuery(client.from(table).select(columns)).range(from, from + 499);
    if (error) throw error;
    rows.push(...(data || []));
    if (!data || data.length < 500) return rows;
  }
}
function localMidnight(year: number, month: number) {
  const noon = new Date(Date.UTC(year, month, 1, 12));
  const zone = new Intl.DateTimeFormat("en-US", { timeZone: "Europe/Belgrade", timeZoneName: "shortOffset" }).formatToParts(noon).find(p => p.type === "timeZoneName")?.value || "GMT+1";
  const m = zone.match(/GMT([+-])(\d{1,2})(?::(\d{2}))?/);
  const offset = m ? (m[1] === "-" ? -1 : 1) * (Number(m[2]) + Number(m[3] || 0) / 60) : 1;
  return new Date(Date.UTC(year, month, 1) - offset * 3600000);
}
function addTable(doc: any, title: string, head: string[], body: any[][], y: number) {
  if (y > 175) { doc.addPage(); y = 16; }
  doc.setFontSize(11);
  doc.text(clean(title), 14, y);
  autoTable(doc, { startY: y + 3, head: [head.map(clean)], body, styles: { fontSize: 7, cellPadding: 2 }, headStyles: { fillColor: [70, 58, 38] }, margin: { left: 14, right: 14 } });
  return ((doc as any).lastAutoTable?.finalY || y + 12) + 8;
}
async function sendArchiveEmail(admin: any, archive: any) {
  const apiKey = Deno.env.get("RESEND_API_KEY"), sender = Deno.env.get("RESEND_FROM_EMAIL");
  if (!apiKey || !sender) {
    await admin.from("business_archives").update({ email_status: "not_configured", email_error: "Podesiti RESEND_API_KEY i RESEND_FROM_EMAIL u Supabase Edge Function Secrets." }).eq("id", archive.id);
    return "not_configured";
  }
  const { data: file, error } = await admin.storage.from("pos-archives").download(archive.pdf_path);
  if (error || !file) throw new Error("PDF nije dostupan za slanje.");
  const bytes = new Uint8Array(await file.arrayBuffer());
  if (bytes.length > 20 * 1024 * 1024) throw new Error("PDF prelazi limit od 20 MB za mejl prilog.");
  let binary = "";
  for (let i = 0; i < bytes.length; i += 0x8000) binary += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
  const period = new Date(archive.period_start).toLocaleDateString("sr-RS") + " – " + new Date(archive.period_end).toLocaleDateString("sr-RS");
  const response = await fetch("https://api.resend.com/emails", {
    method: "POST", headers: { Authorization: `Bearer ${apiKey}`, "Content-Type": "application/json" },
    body: JSON.stringify({
      from: sender, to: [MAILBOX], subject: `POS arhiva – ${period}`,
      text: `U prilogu je automatska polugodisnja POS arhiva.\nPeriod: ${period}\nPorudzbine: ${archive.order_count}\nUplate: ${archive.payment_count}\nAktivnosti: ${archive.activity_count}\nID arhive: ${archive.id}`,
      attachments: [{ filename: `POS-polugodisnja-arhiva-${archive.id}.pdf`, content: btoa(binary) }],
    }),
  });
  const result = await response.json().catch(() => ({}));
  if (!response.ok) throw new Error(typeof result.message === "string" ? result.message : "Provajder nije prihvatio mejl.");
  await admin.from("business_archives").update({ email_status: "sent", email_sent_at: new Date().toISOString(), email_error: null, email_provider_id: result.id || null }).eq("id", archive.id);
  return "sent";
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  const reply = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });
  if (req.method !== "POST") return reply({ error: "Method not allowed" }, 405);
  const token = req.headers.get("x-cron-token");
  if (!token) return reply({ error: "Unauthorized" }, 401);
  const url = Deno.env.get("SUPABASE_URL"), serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !serviceKey) return reply({ error: "Supabase environment missing" }, 500);
  const admin = createClient(url, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });
  const { data: valid, error: validationError } = await admin.rpc("validate_archive_cron_token", { p_token: token });
  if (validationError || valid !== true) return reply({ error: "Unauthorized" }, 401);

  try {
    const now = new Date(), month = now.getUTCMonth();
    if (month !== 0 && month !== 6) return reply({ skipped: true, reason: "Not a semiannual archive month." });
    const end = localMidnight(now.getUTCFullYear(), month);
    const start = localMidnight(month === 0 ? now.getUTCFullYear() - 1 : now.getUTCFullYear(), month === 0 ? 6 : 0);
    const startIso = start.toISOString(), endIso = end.toISOString();

    const { data: existing, error: existingError } = await admin.from("business_archives").select("*")
      .eq("venue_id", VENUE).eq("archive_type", "semiannual").eq("period_start", startIso).maybeSingle();
    if (existingError) throw existingError;
    if (existing) {
      let status = existing.email_status;
      if (status !== "sent") {
        try { status = await sendArchiveEmail(admin, existing); }
        catch (e) { status = "failed"; await admin.from("business_archives").update({ email_status: "failed", email_error: String(e).slice(0, 1000) }).eq("id", existing.id); }
      }
      return reply({ ok: true, existing: true, archive_id: existing.id, email_status: status, cleanup: "deferred_until_admin_login" });
    }

    const orders = await allRows(admin, "orders", "*", q => q.eq("venue_id", VENUE).eq("status", "zavrseno").is("request_type", null).gte("created_at", startIso).lt("created_at", endIso).order("created_at"));
    const orderIds = orders.map(o => o.id), payments: any[] = [];
    for (let i = 0; i < orderIds.length; i += 250) {
      const batch = orderIds.slice(i, i + 250);
      payments.push(...await allRows(admin, "order_payments", "*", q => q.eq("venue_id", VENUE).in("order_id", batch).order("created_at")));
    }
    const activity = await allRows(admin, "order_activity", "*", q => q.eq("venue_id", VENUE).gte("created_at", startIso).lt("created_at", endIso).order("created_at"));
    const shifts = await allRows(admin, "cash_shifts", "*", q => q.eq("venue_id", VENUE).gte("opened_at", startIso).lt("opened_at", endIso).order("opened_at"));
    if (!orders.length && !activity.length && !shifts.length) return reply({ ok: true, empty: true, period_start: startIso, period_end: endIso });

    const [recipes, stock, owner, venue] = await Promise.all([
      allRows(admin, "inventory_recipes", "menu_item_id,inventory_item_id,quantity_per_item", q => q.eq("venue_id", VENUE)),
      allRows(admin, "inventory_items", "id,cost_price", q => q.eq("venue_id", VENUE)),
      admin.from("venue_members").select("user_id").eq("venue_id", VENUE).eq("role", "owner").eq("is_active", true).limit(1).maybeSingle(),
      admin.from("venues").select("name").eq("id", VENUE).maybeSingle(),
    ]);
    if (owner.error || !owner.data?.user_id) throw new Error("Nije pronađen aktivan vlasnik za evidenciju arhive.");
    const costMap = new Map(stock.map((x: any) => [x.id, x.cost_price == null ? null : Number(x.cost_price)]));
    const menuCost = new Map<string, any>();
    recipes.forEach((r: any) => {
      const c = costMap.get(r.inventory_item_id), row = menuCost.get(r.menu_item_id) || { cost: 0, complete: true };
      if (c == null) row.complete = false; else row.cost += Number(r.quantity_per_item) * Number(c);
      menuCost.set(r.menu_item_id, row);
    });
    const archivedOrders = orders.map((o: any) => ({ ...o, items: (Array.isArray(o.items) ? o.items : []).map((item: any) => {
      const c = menuCost.get(item.id || item.menu_item_id);
      return { ...item, archive_unit_cost: c?.complete ? c.cost : null };
    }) }));
    const userIds = [...new Set([...activity.map((x: any) => x.user_id), ...payments.map((x: any) => x.paid_by), ...shifts.flatMap((x: any) => [x.opened_by, x.closed_by])].filter(Boolean))];
    const profiles: any[] = [];
    for (let i = 0; i < userIds.length; i += 250) {
      const batch = userIds.slice(i, i + 250);
      profiles.push(...await allRows(admin, "profiles", "user_id,display_name", q => q.in("user_id", batch)));
    }
    const names = Object.fromEntries(profiles.map((p: any) => [p.user_id, p.display_name || "Zaposleni"]));
    const venueName = venue.data?.name || "POS SISTEM", archivedAt = new Date().toISOString();
    const snapshot = { orders: archivedOrders, payments, activity, shifts, employee_names: names, venue_name: venueName, archived_at: archivedAt, period_start: startIso, period_end: endIso };

    const doc = new jsPDF({ orientation: "landscape", unit: "mm", format: "a4" });
    doc.setFontSize(18); doc.text(clean(venueName), 14, 16);
    doc.setFontSize(12); doc.text("POLUGODISNJA ARHIVA POS POSLOVANJA", 14, 24);
    doc.setFontSize(9); doc.text("Period: " + clean(start.toLocaleDateString("sr-RS") + " - " + end.toLocaleDateString("sr-RS")), 14, 30);
    doc.text("Datum arhiviranja: " + clean(new Date(archivedAt).toLocaleString("sr-RS")), 14, 35);
    let y = addTable(doc, "ZAVRSENE PORUDZBINE", ["Datum", "Sto", "Stavke", "Ukupno", "Naplata"], archivedOrders.map((o: any) => [
      clean(new Date(o.created_at).toLocaleString("sr-RS")), clean(o.table_number),
      clean((o.items || []).map((x: any) => (x.name || x.naziv || "Artikal") + " x" + (x.quantity ?? x.kolicina ?? 1)).join(", ")),
      money(o.total), clean(o.payment_method || payments.filter((p: any) => p.order_id === o.id).map((p: any) => p.payment_method).join(", ") || "—")
    ]), 40);
    const daily = new Map<string, number>(), monthly = new Map<string, number>(), productTotals = new Map<string, any>();
    archivedOrders.forEach((o: any) => {
      const date = new Date(o.created_at), day = date.toISOString().slice(0, 10), m = day.slice(0, 7);
      daily.set(day, (daily.get(day) || 0) + Number(o.total || 0)); monthly.set(m, (monthly.get(m) || 0) + Number(o.total || 0));
      (o.items || []).forEach((item: any) => {
        const k = item.id || item.name || item.naziv || "unknown", row = productTotals.get(k) || { name: item.name || item.naziv || "Artikal", qty: 0, total: 0 };
        const qty = Number(item.quantity ?? item.kolicina ?? 1); row.qty += qty; row.total += Number(item.price || 0) * qty; productTotals.set(k, row);
      });
    });
    y = addTable(doc, "DNEVNI PROMET", ["Datum", "Broj porudzbina", "Promet"], [...daily.entries()].sort().map(([day, total]) => [day, archivedOrders.filter((o: any) => new Date(o.created_at).toISOString().slice(0, 10) === day).length, money(total)]), y);
    y = addTable(doc, "MESECNI PROMET", ["Mesec", "Broj porudzbina", "Promet"], [...monthly.entries()].sort().map(([m, total]) => [m, archivedOrders.filter((o: any) => new Date(o.created_at).toISOString().slice(0, 7) === m).length, money(total)]), y);
    y = addTable(doc, "PRODAJA ARTIKALA", ["Artikal", "Kolicina", "Promet"], [...productTotals.values()].sort((a: any, b: any) => b.qty - a.qty).map((x: any) => [clean(x.name), x.qty, money(x.total)]), y);
    y = addTable(doc, "UPLATE", ["Vreme", "Sto", "Zaposleni", "Nacin", "Iznos", "Primljeno", "Kusur"], payments.map((p: any) => {
      const order = archivedOrders.find((o: any) => o.id === p.order_id);
      return [clean(new Date(p.created_at).toLocaleString("sr-RS")), clean(order?.table_number), clean(names[p.paid_by]), clean(p.payment_method), money(p.amount), money(p.received_amount), money(p.change_amount)];
    }), y);
    y = addTable(doc, "AKTIVNOST ZAPOSLENIH", ["Vreme", "Zaposleni", "Radnja", "Detalji"], activity.map((a: any) => [
      clean(new Date(a.created_at).toLocaleString("sr-RS")), clean(names[a.user_id] || "Sistem"), clean(a.action), clean([a.old_value, a.new_value].filter(Boolean).join(" -> "))
    ]), y);
    if (shifts.length) addTable(doc, "SMENE", ["Otvorena", "Otvorio", "Zatvorena", "Zatvorio", "Pocetni novac", "Promet", "Prebrojano", "Razlika", "Napomena"], shifts.map((x: any) => [
      clean(new Date(x.opened_at).toLocaleString("sr-RS")), clean(names[x.opened_by]), clean(x.closed_at ? new Date(x.closed_at).toLocaleString("sr-RS") : "Otvorena"),
      clean(names[x.closed_by]), money(x.opening_cash), money(x.cash_sales), money(x.counted_cash), money(x.difference), clean(x.notes)
    ]), y);
    doc.setFontSize(8); doc.text(clean("Ukupno porudzbina: " + orders.length + " | Uplata: " + payments.length + " | Aktivnosti: " + activity.length), 14, doc.internal.pageSize.height - 8);

    const pdf = new Uint8Array(doc.output("arraybuffer")), archiveId = crypto.randomUUID();
    const path = VENUE + "/" + new Date().toISOString().slice(0, 10) + "-" + archiveId + ".pdf";
    const upload = await admin.storage.from("pos-archives").upload(path, new Blob([pdf], { type: "application/pdf" }), { contentType: "application/pdf", upsert: false });
    if (upload.error) throw upload.error;
    const insert = await admin.from("business_archives").insert({
      id: archiveId, venue_id: VENUE, archive_type: "semiannual", period_start: startIso, period_end: endIso,
      pdf_path: path, order_count: orders.length, payment_count: payments.length, activity_count: activity.length,
      created_by: owner.data.user_id, snapshot,
    });
    if (insert.error) throw insert.error;
    const archive = { id: archiveId, pdf_path: path, archive_type: "semiannual", period_start: startIso, period_end: endIso, order_count: orders.length, payment_count: payments.length, activity_count: activity.length };
    let emailStatus = "not_configured";
    try { emailStatus = await sendArchiveEmail(admin, archive); }
    catch (e) {
      emailStatus = "failed";
      await admin.from("business_archives").update({ email_status: "failed", email_error: String(e).slice(0, 1000) }).eq("id", archiveId);
    }
    return reply({ ok: true, archive_id: archiveId, period_start: startIso, period_end: endIso, orders: orders.length, payments: payments.length, activity: activity.length, email_status: emailStatus, cleanup: "deferred_until_admin_login" });
  } catch (e) {
    console.error("Automatic semiannual archive failed:", e);
    return reply({ error: e instanceof Error ? e.message : String(e) }, 500);
  }
});
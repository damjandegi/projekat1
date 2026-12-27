import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.1";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  const json = (body: unknown, status = 200) =>
    new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const authHeader = req.headers.get("Authorization");
  if (!authHeader?.startsWith("Bearer ")) return json({ error: "Prijava je obavezna." }, 401);
  const url = Deno.env.get("SUPABASE_URL");
  const anon = Deno.env.get("SUPABASE_ANON_KEY");
  const service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !anon || !service) return json({ error: "Nedostaje Supabase konfiguracija." }, 500);

  const userClient = createClient(url, anon, { global: { headers: { Authorization: authHeader } }, auth: { persistSession: false } });
  const { data: authData, error: authError } = await userClient.auth.getUser();
  if (authError || !authData.user) return json({ error: "Nevažeća sesija." }, 401);

  let input: { archive_id?: string };
  try { input = await req.json(); } catch { return json({ error: "Neispravan zahtev." }, 400); }
  if (!input.archive_id || !/^[0-9a-f-]{36}$/i.test(input.archive_id)) return json({ error: "Nedostaje ID arhive." }, 400);

  const admin = createClient(url, service, { auth: { persistSession: false } });
  const { data: archive, error: archiveError } = await admin.from("business_archives")
    .select("id,venue_id,pdf_path,archive_type,period_start,period_end,order_count,payment_count,activity_count,email_status,email_recipient")
    .eq("id", input.archive_id).maybeSingle();
  if (archiveError) { console.error("Archive lookup failed:", archiveError.message, archiveError.code, archiveError.details, archiveError.hint); return json({ error: "Greška pri čitanju arhive.", diagnostic: archiveError.message, code: archiveError.code || null }, 500); }
  if (!archive) return json({ error: "Arhiva nije pronađena." }, 404);
  const { data: membership, error: membershipError } = await admin.from("venue_members")
    .select("role,is_active").eq("user_id", authData.user.id).eq("venue_id", archive.venue_id).maybeSingle();
  if (membershipError || !membership?.is_active || !["owner", "admin"].includes(membership.role)) {
    return json({ error: "Samo aktivni vlasnik ili administrator tog lokala mogu poslati arhivu." }, 403);
  }
  if (archive.email_status === "sent") return json({ ok: true, already_sent: true });

  const resendKey = Deno.env.get("RESEND_API_KEY");
  const from = Deno.env.get("RESEND_FROM_EMAIL");
  if (!resendKey || !from) {
    await admin.from("business_archives").update({
      email_status: "not_configured",
      email_error: "Podesiti RESEND_API_KEY i RESEND_FROM_EMAIL u Supabase Edge Function Secrets."
    }).eq("id", archive.id);
    return json({ error: "Slanje mejla još nije podešeno. PDF je bezbedno sačuvan u arhivi." }, 503);
  }

  const { data: pdf, error: downloadError } = await admin.storage.from("pos-archives").download(archive.pdf_path);
  if (downloadError || !pdf) {
    await admin.from("business_archives").update({ email_status: "failed", email_error: "PDF nije moguće preuzeti iz privatne arhive." }).eq("id", archive.id);
    return json({ error: "PDF nije moguće preuzeti." }, 500);
  }
  const bytes = new Uint8Array(await pdf.arrayBuffer());
  if (bytes.byteLength > 20 * 1024 * 1024) {
    await admin.from("business_archives").update({ email_status: "failed", email_error: "PDF prelazi limit od 20 MB za prilog." }).eq("id", archive.id);
    return json({ error: "PDF je veći od dozvoljenog priloga (20 MB)." }, 413);
  }
  let binary = "";
  for (let i = 0; i < bytes.length; i += 0x8000) binary += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
  const period = archive.period_start
    ? new Date(archive.period_start).toLocaleDateString("sr-RS") + " – " + new Date(archive.period_end).toLocaleDateString("sr-RS")
    : new Date().toLocaleDateString("sr-RS");
  const response = await fetch("https://api.resend.com/emails", {
    method: "POST",
    headers: { Authorization: `Bearer ${resendKey}`, "Content-Type": "application/json" },
    body: JSON.stringify({
      from, to: [archive.email_recipient || "damjandegi1@gmail.com"],
      subject: `POS arhiva – ${period}`,
      text: `U prilogu je PDF arhiva POS sistema.\nPeriod: ${period}\nPorudžbine: ${archive.order_count}\nUplate: ${archive.payment_count}\nAktivnosti: ${archive.activity_count}\nID arhive: ${archive.id}`,
      attachments: [{ filename: `POS-arhiva-${archive.archive_type}-${archive.id}.pdf`, content: btoa(binary) }],
    }),
  });
  const result = await response.json().catch(() => ({}));
  if (!response.ok) {
    const message = typeof result.message === "string" ? result.message : "Provajder nije prihvatio poruku.";
    await admin.from("business_archives").update({ email_status: "failed", email_error: message.slice(0, 1000) }).eq("id", archive.id);
    return json({ error: "Mejl nije poslat: " + message }, 502);
  }
  await admin.from("business_archives").update({
    email_status: "sent", email_sent_at: new Date().toISOString(), email_error: null, email_provider_id: result.id || null,
  }).eq("id", archive.id);
  return json({ ok: true, recipient: archive.email_recipient, provider_id: result.id || null });
});
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

async function hashClientIp(ip: string, pepper: string): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(ip + ":" + pepper));
  return Array.from(new Uint8Array(digest)).map((byte) => byte.toString(16).padStart(2, "0")).join("");
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  const respond = (data: unknown, status = 200) => new Response(JSON.stringify(data), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json", "Cache-Control": "no-store" },
  });
  try {
    if (req.method !== "POST") return respond({ error: "Method not allowed." }, 405);
    if (Number(req.headers.get("content-length") || 0) > 24000) return respond({ error: "Zahtev je prevelik." }, 413);
    const body = await req.json();
    const { action, pin, token, items } = body ?? {};
    const expectedPin = Deno.env.get("PARTNER_PIN");
    if (!expectedPin) {
      console.error("PARTNER_PIN secret is not configured.");
      return respond({ error: "Partner pristup trenutno nije konfigurisan." }, 503);
    }
    const supabase = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const clientIp = req.headers.get("cf-connecting-ip") || req.headers.get("x-real-ip") || req.headers.get("x-forwarded-for")?.split(",")[0]?.trim() || "unknown";
    const ipHash = await hashClientIp(clientIp, expectedPin);
    const pinValid = typeof pin === "string" && pin === expectedPin;
    const { data: allowed, error: rateError } = await supabase.rpc("register_partner_pin_attempt", {
      p_ip_hash: ipHash, p_failed: !pinValid,
    });
    if (rateError) throw rateError;
    if (allowed !== true) return respond({ error: "Previše pogrešnih PIN pokušaja. Sačekajte 15 minuta." }, 429);
    if (!pinValid) return respond({ error: "Pogrešan PIN." }, 401);
    if (action === "verify") return respond({ success: true });
    if (action !== "order") return respond({ error: "Nepoznata akcija." }, 400);
    if (typeof token !== "string" || !/^[0-9a-fA-F]{64}$/.test(token)) return respond({ error: "Nevažeći QR/NFC token." }, 400);
    if (!Array.isArray(items) || items.length < 1 || items.length > 50) return respond({ error: "Neispravna porudžbina." }, 400);
    const { data: orderId, error } = await supabase.rpc("create_partner_guest_order", { p_token: token, p_items: items });
    if (error) {
      console.error("Partner order RPC:", error);
      return respond({ error: error.message || "Porudžbina nije poslata." }, 400);
    }
    return respond({ success: true, order_id: orderId });
  } catch (error) {
    console.error("PARTNER ORDER ERROR:", error);
    return respond({ error: error instanceof Error ? error.message : "Interna greška." }, 500);
  }
});
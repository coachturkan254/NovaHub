import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json; charset=utf-8" },
  });

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ ResultCode: 1, ResultDesc: "Method not allowed" }, 405);

  try {
    // Safaricom callbacks do not use Supabase user JWTs. Protect this public
    // endpoint with a long random path token stored only as a Supabase secret.
    const token = Deno.env.get("C2B_CALLBACK_TOKEN");
    const expectedPath = token ? `/payment-hook/${token}` : "";
    if (!token || new URL(req.url).pathname !== expectedPath) {
      return json({ ResultCode: 1, ResultDesc: "Not found" }, 404);
    }

    const supabaseUrl = Deno.env.get("SUPABASE_URL");
    const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    if (!supabaseUrl || !serviceRoleKey) {
      console.error("Missing Supabase server configuration");
      return json({ ResultCode: 1, ResultDesc: "Service unavailable" }, 503);
    }

    const payload = await req.json();
    const transId = String(payload?.TransID || "").trim().toUpperCase();
    const amount = Number(payload?.TransAmount);
    const shortcode = String(payload?.BusinessShortCode || "").trim();

    if (!transId || transId.length > 32 || !Number.isFinite(amount) || amount <= 0 || !shortcode) {
      return json({ ResultCode: 1, ResultDesc: "Invalid payment notification" }, 400);
    }

    // Optional allow-list is configured after Safaricom confirms whether the
    // production C2B shortcode is the Store Number or the Till number.
    const allowed = (Deno.env.get("C2B_ALLOWED_SHORTCODES") || "")
      .split(",").map((v) => v.trim()).filter(Boolean);
    if (allowed.length && !allowed.includes(shortcode)) {
      console.warn("Ignored C2B notification for unexpected shortcode", shortcode);
      return json({ ResultCode: 1, ResultDesc: "Unexpected shortcode" }, 400);
    }

    const admin = createClient(supabaseUrl, serviceRoleKey, {
      auth: { persistSession: false, autoRefreshToken: false },
    });

    const record = {
      trans_id: transId,
      trans_amount: amount,
      business_shortcode: shortcode,
      trans_time: payload?.TransTime ? String(payload.TransTime) : null,
      bill_ref_number: payload?.BillRefNumber ? String(payload.BillRefNumber) : null,
      invoice_number: payload?.InvoiceNumber ? String(payload.InvoiceNumber) : null,
      masked_msisdn: payload?.MSISDN ? String(payload.MSISDN) : null,
      first_name: payload?.FirstName ? String(payload.FirstName) : null,
      middle_name: payload?.MiddleName ? String(payload.MiddleName) : null,
      last_name: payload?.LastName ? String(payload.LastName) : null,
      raw_payload: payload,
    };

    const { error } = await admin.from("mpesa_c2b_payments").upsert(record, {
      onConflict: "trans_id",
      ignoreDuplicates: true,
    });

    if (error) {
      console.error("Could not persist C2B confirmation", error);
      // Non-2xx lets Safaricom/reconciliation procedures identify delivery issues.
      return json({ ResultCode: 1, ResultDesc: "Could not record payment" }, 500);
    }

    return json({ ResultCode: 0, ResultDesc: "Accepted" });
  } catch (error) {
    console.error("payment-hook error", error);
    return json({ ResultCode: 1, ResultDesc: "Invalid request" }, 400);
  }
});

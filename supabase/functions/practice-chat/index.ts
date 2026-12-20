import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, x-supabase-api-version",
  "Access-Control-Max-Age": "86400",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const reply = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return reply({ error: "Method not allowed." }, 405);

  try {
    const authHeader = req.headers.get("Authorization");
    if (!authHeader) return reply({ error: "Please sign in again." }, 401);

    const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
    const anonKey = Deno.env.get("SUPABASE_ANON_KEY")!;
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
    const groqKey = Deno.env.get("GROQ_API_KEY");
    if (!groqKey) return reply({ error: "The AI service is not configured yet. Add GROQ_API_KEY to Supabase Edge Function secrets." }, 503);

    const userClient = createClient(supabaseUrl, anonKey, {
      global: { headers: { Authorization: authHeader } },
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const { data: userData, error: userError } = await userClient.auth.getUser();
    if (userError || !userData.user) return reply({ error: "Your login session is invalid. Please sign in again." }, 401);

    const body = await req.json();
    const sessionId = String(body.session_id || "");
    const message = String(body.message || "").trim();
    const history = Array.isArray(body.history) ? body.history.slice(-10) : [];
    if (!/^[0-9a-f-]{36}$/i.test(sessionId)) return reply({ error: "Invalid session." }, 400);
    if (!message || message.length > 2000) return reply({ error: "Write a message of up to 2,000 characters." }, 400);

    const admin = createClient(supabaseUrl, serviceKey, {
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const { data: session, error: sessionError } = await admin
      .from("practice_sessions")
      .select("id,user_id,activity_type,profile_name,language,started_at,expires_at,claimed_at")
      .eq("id", sessionId)
      .eq("user_id", userData.user.id)
      .maybeSingle();

    if (sessionError || !session) return reply({ error: "Practice session not found." }, 404);
    const now = Date.now();
    if (session.claimed_at || now >= new Date(session.expires_at).getTime()) {
      return reply({ error: "This three-minute session has ended." }, 410);
    }
    if (now < new Date(session.started_at).getTime()) return reply({ error: "Session has not started." }, 400);

    const isTeaching = session.activity_type === "teaching";
    const systemPrompt = isTeaching
      ? `You are ${session.profile_name}, a clearly virtual language learner practising ${session.language || "a language"} with the member. The member is the teacher. Ask natural beginner-friendly questions, make occasional realistic learner mistakes, and invite the member to teach vocabulary, pronunciation, and simple phrases. Be warm, curious, respectful, and concise. Do not claim to be a real human. Keep each reply to 1-3 short sentences.`
      : `You are ${session.profile_name}, a clearly virtual conversation partner. Have a natural, friendly conversation about everyday life, interests, travel, culture, learning, and hobbies. Be warm, curious, respectful, and concise. Do not claim to be a real human. Keep each reply to 1-3 short sentences.`;

    const safeHistory = history
      .filter((item: any) => item && ["user", "assistant"].includes(item.role) && typeof item.content === "string")
      .map((item: any) => ({ role: item.role, content: item.content.slice(0, 2000) }));

    const aiResponse = await fetch("https://api.groq.com/openai/v1/chat/completions", {
      method: "POST",
      headers: { "Authorization": `Bearer ${groqKey}`, "Content-Type": "application/json" },
      body: JSON.stringify({
        model: "llama-3.3-70b-versatile",
        temperature: 0.8,
        max_tokens: 180,
        messages: [{ role: "system", content: systemPrompt }, ...safeHistory, { role: "user", content: message }],
      }),
    });

    const aiData = await aiResponse.json();
    if (!aiResponse.ok) {
      console.error("Groq request failed", aiData);
      return reply({ error: "The conversation service could not reply just now. Please try again." }, 502);
    }

    const answer = aiData.choices?.[0]?.message?.content?.trim();
    if (!answer) return reply({ error: "The conversation service returned an empty reply." }, 502);

    const { error: countError } = await admin.rpc("record_practice_message", { p_session_id: sessionId });
    if (countError) return reply({ error: "This session has ended. You can no longer send messages." }, 410);

    return reply({ reply: answer });
  } catch (error) {
    console.error("practice-chat error", error);
    return reply({ error: "Something went wrong. Please try again." }, 500);
  }
});

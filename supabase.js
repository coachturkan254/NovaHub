
import { createClient } from
  "https://esm.sh/@supabase/supabase-js@2";

const SUPABASE_URL = "PASTE_YOUR_NOVAHUB_PROJECT_URL_HERE";
const SUPABASE_PUBLISHABLE_KEY = "PASTE_YOUR_NOVAHUB_PUBLISHABLE_KEY_HERE";

if (
  SUPABASE_URL.includes("PASTE_") ||
  SUPABASE_PUBLISHABLE_KEY.includes("PASTE_")
) {
  throw new Error("Add your NovaHub Supabase connection details.");
}

export const supabase = createClient(
  SUPABASE_URL,
  SUPABASE_PUBLISHABLE_KEY,
  {
    auth: {
      persistSession: true,
      autoRefreshToken: true,
      detectSessionInUrl: true
    }
  }
);

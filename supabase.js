
import { createClient } from
  "https://esm.sh/@supabase/supabase-js@2";

// NovaHub Supabase connection
const SUPABASE_URL = "https://igdqufawrkgipyhyecyf.supabase.co";

const SUPABASE_PUBLISHABLE_KEY =
  "sb_publishable_x2FSf0hqWbYuffBJ_cGXog_dKePhYd4";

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

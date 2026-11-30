import { createClient } from 'npm:@supabase/supabase-js@2.112.3';
import { createAssistantHandler } from './handler.js';
import { DEFAULT_ASSISTANT_MODEL } from './knowledge.js';
import { loadAssistantContext } from './context.js';

const url = Deno.env.get('SUPABASE_URL')!;
const authOptions = { persistSession: false, autoRefreshToken: false };
const admin = createClient(url, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, { auth: authOptions });
Deno.serve(createAssistantHandler({
  apiKey: Deno.env.get('OPENROUTER_API_KEY'),
  model: Deno.env.get('OPENROUTER_MODEL') || DEFAULT_ASSISTANT_MODEL,
  allowedOrigins: (Deno.env.get('APP_ALLOWED_ORIGINS') || 'https://devnnex.github.io,http://localhost:5173,http://127.0.0.1:5173').split(',').map((origin) => origin.trim()),
  async authenticate(authorization: string) {
    if (!authorization.startsWith('Bearer ')) throw new Error('UNAUTHORIZED');
    const client = createClient(url, Deno.env.get('SUPABASE_ANON_KEY')!, { global: { headers: { Authorization: authorization } }, auth: authOptions });
    const { data: identity, error } = await client.auth.getUser(authorization.slice(7));
    if (error || !identity.user) throw new Error('UNAUTHORIZED');
    const { data: profile, error: profileError } = await client.rpc('get_current_user');
    if (profileError || profile?.id !== identity.user.id) throw new Error('UNAUTHORIZED');
    return profile;
  },
  async consumeQuota(userId: string) {
    const configured = Number(Deno.env.get('ASSISTANT_GLOBAL_DAILY_LIMIT') || 45);
    const { data, error } = await admin.rpc('consume_assistant_quota', { p_user: userId, p_global_limit: Number.isInteger(configured) && configured > 0 ? Math.min(configured, 900) : 45 });
    if (error) throw new Error('QUOTA_UNAVAILABLE');
    return data;
  },
  async loadContext(_profile: unknown, input: { messages: { role: string; content: string }[]; timeZone?: string }, authorization = '') {
    const client = createClient(url, Deno.env.get('SUPABASE_ANON_KEY')!, { global: { headers: { Authorization: authorization } }, auth: authOptions });
    return loadAssistantContext({ input, rpc: (name: string, args: object) => client.rpc(name, args).abortSignal(AbortSignal.timeout(6000)) });
  },
}));

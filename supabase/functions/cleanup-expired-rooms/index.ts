import { serve } from 'https://deno.land/std@0.168.0/http/server.ts'
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2'

const corsHeaders = {
    'Access-Control-Allow-Origin': '*',
    'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type, x-cron-secret',
}

function timingSafeEqual(a: string, b: string): boolean {
    if (a.length !== b.length) return false
    let diff = 0
    for (let i = 0; i < a.length; i++) {
        diff |= a.charCodeAt(i) ^ b.charCodeAt(i)
    }
    return diff === 0
}

serve(async (req) => {
    if (req.method === 'OPTIONS') {
        return new Response('ok', { headers: corsHeaders })
    }

    try {
        const supabaseUrl = Deno.env.get('SUPABASE_URL') ?? ''
        const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? ''
        const expectedCronSecret = Deno.env.get('CLEANUP_CRON_SECRET') ?? ''

        const authHeader = req.headers.get('Authorization') ?? ''
        const bearerToken = authHeader.startsWith('Bearer ') ? authHeader.slice(7).trim() : ''
        const cronSecret = req.headers.get('x-cron-secret') ?? ''

        const isServiceRole = Boolean(serviceRoleKey && bearerToken && timingSafeEqual(bearerToken, serviceRoleKey))
        const isValidCron = Boolean(expectedCronSecret && cronSecret && timingSafeEqual(cronSecret, expectedCronSecret))

        if (!isServiceRole && !isValidCron) {
            return new Response(
                JSON.stringify({ success: false, error: 'Unauthorized' }),
                {
                    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
                    status: 401,
                }
            )
        }

        const supabaseClient = createClient(supabaseUrl, serviceRoleKey)
        const { data: rpcSummary, error: rpcErr } = await supabaseClient.rpc('cleanup_stale_rooms_and_matches')

        if (rpcErr) throw rpcErr

        return new Response(JSON.stringify(rpcSummary), {
            headers: { ...corsHeaders, 'Content-Type': 'application/json' },
            status: 200,
        })
    } catch (error: any) {
        console.error('Cleanup error:', error)
        return new Response(
            JSON.stringify({
                success: false,
                error: error.message || 'Cleanup failed',
            }),
            {
                headers: { ...corsHeaders, 'Content-Type': 'application/json' },
                status: 500,
            }
        )
    }
})

import { serve } from 'https://deno.land/std@0.168.0/http/server.ts'
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2'

const corsHeaders = {
    'Access-Control-Allow-Origin': '*',
    'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
}

serve(async (req) => {
    if (req.method === 'OPTIONS') {
        return new Response('ok', { headers: corsHeaders })
    }

    try {
        const supabaseUrl = Deno.env.get('SUPABASE_URL') ?? ''
        const supabaseAnonKey = Deno.env.get('SUPABASE_ANON_KEY') ?? ''
        const authHeader = req.headers.get('Authorization')

        const supabaseClient = createClient(supabaseUrl, supabaseAnonKey, {
            global: {
                headers: authHeader ? { Authorization: authHeader } : {},
            },
        })

        const { matchId, playerId, playerSecret, questionId, selectedAnswerIndex, timeTakenMs } = await req.json()

        if (!matchId || !playerId || !questionId) {
            throw new Error('Missing required fields')
        }

        if (typeof selectedAnswerIndex !== 'number' || selectedAnswerIndex < -1 || selectedAnswerIndex > 3) {
            throw new Error('Invalid answer index')
        }

        const safeTimeTaken = typeof timeTakenMs === 'number' && Number.isFinite(timeTakenMs) && timeTakenMs >= 0
            ? Math.round(timeTakenMs)
            : 0

        const { data: rpcData, error: rpcError } = await supabaseClient.rpc('submit_player_answer', {
            p_match_id: matchId,
            p_player_id: playerId,
            p_question_id: questionId,
            p_selected_answer_index: selectedAnswerIndex,
            p_time_taken_ms: safeTimeTaken,
            p_player_secret: playerSecret ?? null,
        })

        if (rpcError) throw rpcError
        if (!rpcData?.success) {
            return new Response(
                JSON.stringify({
                    success: false,
                    error: rpcData?.error || 'Failed to submit answer',
                }),
                {
                    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
                    status: 400,
                }
            )
        }

        return new Response(JSON.stringify(rpcData), {
            headers: { ...corsHeaders, 'Content-Type': 'application/json' },
            status: 200,
        })
    } catch (error: any) {
        return new Response(
            JSON.stringify({
                success: false,
                error: error.message || 'Failed to submit answer',
            }),
            {
                headers: { ...corsHeaders, 'Content-Type': 'application/json' },
                status: 400,
            }
        )
    }
})

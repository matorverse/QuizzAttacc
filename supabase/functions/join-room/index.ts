import { serve } from 'https://deno.land/std@0.168.0/http/server.ts'
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2'

const corsHeaders = {
    'Access-Control-Allow-Origin': '*',
    'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
}

const NAMED_ENTITIES: Record<string, string> = {
    quot: '"', apos: "'", amp: '&', lt: '<', gt: '>', nbsp: ' ', deg: '°',
    eacute: 'é', Eacute: 'É', egrave: 'è', Egrave: 'È', ecirc: 'ê', euml: 'ë', Euml: 'Ë',
    aacute: 'á', Aacute: 'Á', agrave: 'à', acirc: 'â', auml: 'ä', Auml: 'Ä', aring: 'å', Aring: 'Å', aelig: 'æ', AElig: 'Æ',
    iacute: 'í', Iacute: 'Í', igrave: 'ì', icirc: 'î', iuml: 'ï', Iuml: 'Ï',
    oacute: 'ó', Oacute: 'Ó', ograve: 'ò', ocirc: 'ô', ouml: 'ö', Ouml: 'Ö', oslash: 'ø', Oslash: 'Ø',
    uacute: 'ú', Uacute: 'Ú', ugrave: 'ù', ucirc: 'û', uuml: 'ü', Uuml: 'Ü',
    ntilde: 'ñ', Ntilde: 'Ñ', ccedil: 'ç', Ccedil: 'Ç', szlig: 'ß', micro: 'µ',
    shy: '', hellip: '…', rsquo: "'", lsquo: "'", rdquo: '"', ldquo: '"', ndash: '–', mdash: '—',
    copy: '©', reg: '®', trade: '™', euro: '€', pound: '£', yen: '¥', cent: '¢', times: '×', divide: '÷',
}

function decodeEntities(text: string): string {
    if (!text) return ''
    return text
        .replace(/&#(\d+);/g, (_, dec) => String.fromCodePoint(Number(dec)))
        .replace(/&#x([0-9a-fA-F]+);/g, (_, hex) => String.fromCodePoint(parseInt(hex, 16)))
        .replace(/&([a-zA-Z]+);/g, (match, name) =>
            Object.prototype.hasOwnProperty.call(NAMED_ENTITIES, name) ? NAMED_ENTITIES[name] : match
        )
}

const OPENTDB_CATEGORY_IDS: Record<string, number> = {
    'General Knowledge': 9,
    'Science': 17,
    'History': 23,
    'Pop Culture': 11,
    'Sports': 21,
    'Movies': 11,
    'TV Shows': 14,
    'Video Games': 15,
    'Music': 12,
    'Anime & Manga': 31,
    'Mythology': 20,
    'Geography': 22,
    'Tech & Computing': 18,
    'Comics': 29,
    'Marvel': 29,
}

async function fetchAndSaveOpenTDBQuestions(serviceClient: any, topic: string, difficulty: string) {
    const catId = OPENTDB_CATEGORY_IDS[topic] || 9
    for (const amount of [15, 10, 5]) {
        const url = `https://opentdb.com/api.php?amount=${amount}&category=${catId}&difficulty=${difficulty}&type=multiple`
        try {
            const res = await fetch(url, { signal: AbortSignal.timeout(3500) })
            if (!res.ok) continue
            const data = await res.json()
            if (data.response_code !== 0 || !Array.isArray(data.results) || data.results.length === 0) {
                continue
            }

            const newQuestions = data.results
                .map((item: any) => {
                    const qText = decodeEntities(item.question).trim()
                    const correctAns = decodeEntities(item.correct_answer).trim()
                    const incorrects = (item.incorrect_answers || []).map((a: string) => decodeEntities(a).trim())
                    const options = [correctAns, ...incorrects]
                    for (let i = options.length - 1; i > 0; i--) {
                        const j = Math.floor(Math.random() * (i + 1))
                        ;[options[i], options[j]] = [options[j], options[i]]
                    }
                    return {
                        topic,
                        difficulty,
                        question_text: qText,
                        options,
                        correct_answer_index: options.indexOf(correctAns),
                        explanation: `${correctAns} is the correct answer.`,
                    }
                })
                .filter((q: any) => q.question_text.length >= 10 && q.options.length === 4 && q.correct_answer_index >= 0)

            if (newQuestions.length === 0) continue

            const { data: inserted } = await serviceClient
                .from('questions')
                .insert(newQuestions)
                .select('id')

            if (inserted && inserted.length > 0) {
                return inserted
            }
        } catch (err) {
            console.error('Dynamic OpenTDB fetch error:', err)
        }
    }
    return []
}

serve(async (req) => {
    if (req.method === 'OPTIONS') {
        return new Response('ok', { headers: corsHeaders })
    }

    try {
        const supabaseUrl = Deno.env.get('SUPABASE_URL') ?? ''
        const supabaseAnonKey = Deno.env.get('SUPABASE_ANON_KEY') ?? ''
        const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? ''
        const authHeader = req.headers.get('Authorization')

        const userClient = createClient(supabaseUrl, supabaseAnonKey, {
            global: {
                headers: authHeader ? { Authorization: authHeader } : {},
            },
        })

        const body = await req.json()
        const displayName = typeof body.displayName === 'string' ? body.displayName.trim() : ''
        const cleanCode = typeof body.roomCode === 'string'
            ? body.roomCode.replace(/[^A-Za-z0-9]/g, '').toUpperCase()
            : ''
        const playerId = body.playerId ?? null
        const playerSecret = body.playerSecret ?? null

        if (displayName.length < 2 || displayName.length > 30) {
            throw new Error('Display name must be 2-30 characters')
        }

        if (cleanCode.length !== 6) {
            throw new Error('Room code must be 6 characters')
        }

        const rpcParams = {
            p_room_code: cleanCode,
            p_display_name: displayName,
            p_player_id: playerId,
            p_player_secret: playerSecret,
        }

        let { data: rpcRes, error: rpcErr } = await userClient.rpc('join_and_setup_match', rpcParams)

        // If DB has insufficient questions on an unseeded instance, dynamically seed from OpenTDB & retry once
        if (!rpcErr && rpcRes?.code === 'INSUFFICIENT_QUESTIONS' && serviceRoleKey) {
            const serviceClient = createClient(supabaseUrl, serviceRoleKey)
            await fetchAndSaveOpenTDBQuestions(
                serviceClient,
                rpcRes.topic || 'General Knowledge',
                rpcRes.difficulty || 'medium'
            )
            const retry = await userClient.rpc('join_and_setup_match', rpcParams)
            rpcRes = retry.data
            rpcErr = retry.error
        }

        if (rpcErr) throw rpcErr
        if (!rpcRes?.success) {
            throw new Error(rpcRes?.error || 'Failed to join room')
        }

        return new Response(JSON.stringify(rpcRes), {
            headers: { ...corsHeaders, 'Content-Type': 'application/json' },
            status: 200,
        })
    } catch (error: any) {
        return new Response(
            JSON.stringify({ success: false, error: error.message || 'Failed to join room' }),
            {
                headers: { ...corsHeaders, 'Content-Type': 'application/json' },
                status: 400,
            }
        )
    }
})

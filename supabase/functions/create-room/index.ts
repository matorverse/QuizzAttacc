import { serve } from 'https://deno.land/std@0.168.0/http/server.ts'
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2'

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
}

const ALLOWED_TOPICS = new Set([
  'General Knowledge',
  'Science',
  'History',
  'Pop Culture',
  'Sports',
  'Movies',
  'TV Shows',
  'Video Games',
  'Music',
  'Anime & Manga',
  'Mythology',
  'Geography',
  'Tech & Computing',
  'Comics',
  'Marvel',
])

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

    const body = await req.json()
    const displayName = typeof body.displayName === 'string' ? body.displayName.trim() : ''
    const topic = body.topic
    const difficulty = body.difficulty
    const questionCount = Number(body.questionCount)
    const timePerQuestion = Number(body.timePerQuestion)
    const playerId = body.playerId ?? null
    const playerSecret = body.playerSecret ?? null
    const tableTheme = typeof body.tableTheme === 'string' ? body.tableTheme : null

    if (displayName.length < 2 || displayName.length > 30) {
      throw new Error('Display name must be 2-30 characters')
    }

    if (!ALLOWED_TOPICS.has(topic)) {
      throw new Error('Invalid trivia topic')
    }

    if (!['easy', 'medium', 'hard'].includes(difficulty)) {
      throw new Error('Invalid difficulty level')
    }

    if (![5, 10, 15].includes(questionCount)) {
      throw new Error('Question count must be 5, 10, or 15')
    }

    if (![10, 15, 20, 30].includes(timePerQuestion)) {
      throw new Error('Time per question must be 10, 15, 20, or 30 seconds')
    }

    const { data, error } = await supabaseClient.rpc('create_room_and_match', {
      p_display_name: displayName,
      p_topic: topic,
      p_difficulty: difficulty,
      p_question_count: questionCount,
      p_time_per_question: timePerQuestion,
      p_player_id: playerId,
      p_player_secret: playerSecret,
      p_table_theme: tableTheme,
    })

    if (error) throw error
    if (!data?.success) {
      throw new Error(data?.error || 'Failed to create room')
    }

    return new Response(JSON.stringify(data), {
      headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      status: 200,
    })
  } catch (error: any) {
    return new Response(
      JSON.stringify({
        success: false,
        error: error.message || 'Failed to create room',
      }),
      {
        headers: { ...corsHeaders, 'Content-Type': 'application/json' },
        status: 400,
      }
    )
  }
})

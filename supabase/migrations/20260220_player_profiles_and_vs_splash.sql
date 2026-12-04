-- ============================================================================
-- PLAYER PROFILES, TAVERN COSMETICS, CAREER STATS & PRE-MATCH VS SPLASH
-- 1. Adds customizable tavern cosmetics to players & host table_theme to rooms
-- 2. Adds player_stats table + H2H index + live updates in generate_match_summary()
-- 3. Adds ensure_and_get_player_profile, update_player_profile, begin_arena_question RPCs
-- 4. Extends create_room_and_match, join_and_setup_match, get_match_arena_state, get_match_results
-- ============================================================================

-- 1. Extend players and rooms with validated cosmetic columns
ALTER TABLE public.players
    ADD COLUMN IF NOT EXISTS avatar_id TEXT NOT NULL DEFAULT 'swords',
    ADD COLUMN IF NOT EXISTS frame_id TEXT NOT NULL DEFAULT 'brass',
    ADD COLUMN IF NOT EXISTS title_id TEXT NOT NULL DEFAULT 'tavern_guest',
    ADD COLUMN IF NOT EXISTS table_theme TEXT NOT NULL DEFAULT 'mahogany';

ALTER TABLE public.players DROP CONSTRAINT IF EXISTS players_avatar_id_check;
ALTER TABLE public.players ADD CONSTRAINT players_avatar_id_check CHECK (
    avatar_id IN ('swords', 'owl', 'quill', 'chalice', 'crown', 'shield', 'torch', 'compass', 'dragon', 'rook')
);

ALTER TABLE public.players DROP CONSTRAINT IF EXISTS players_frame_id_check;
ALTER TABLE public.players ADD CONSTRAINT players_frame_id_check CHECK (
    frame_id IN ('brass', 'silver', 'forest', 'burgundy', 'obsidian', 'royal_gold')
);

ALTER TABLE public.players DROP CONSTRAINT IF EXISTS players_title_id_check;
ALTER TABLE public.players ADD CONSTRAINT players_title_id_check CHECK (
    title_id IN ('tavern_guest', 'ink_scholar', 'quickdraw', 'brass_duelist', 'grand_maester', 'night_owl', 'shieldbearer', 'dice_rogue')
);

ALTER TABLE public.players DROP CONSTRAINT IF EXISTS players_table_theme_check;
ALTER TABLE public.players ADD CONSTRAINT players_table_theme_check CHECK (
    table_theme IN ('mahogany', 'forest_felt', 'midnight_slate', 'royal_burgundy')
);

ALTER TABLE public.rooms
    ADD COLUMN IF NOT EXISTS table_theme TEXT NOT NULL DEFAULT 'mahogany';

ALTER TABLE public.rooms DROP CONSTRAINT IF EXISTS rooms_table_theme_check;
ALTER TABLE public.rooms ADD CONSTRAINT rooms_table_theme_check CHECK (
    table_theme IN ('mahogany', 'forest_felt', 'midnight_slate', 'royal_burgundy')
);

-- 2. Career player_stats table + H2H lookup index
CREATE TABLE IF NOT EXISTS public.player_stats (
    player_id UUID PRIMARY KEY REFERENCES public.players(id) ON DELETE CASCADE,
    matches_played INTEGER NOT NULL DEFAULT 0,
    wins INTEGER NOT NULL DEFAULT 0,
    losses INTEGER NOT NULL DEFAULT 0,
    ties INTEGER NOT NULL DEFAULT 0,
    total_points BIGINT NOT NULL DEFAULT 0,
    total_correct INTEGER NOT NULL DEFAULT 0,
    total_answered INTEGER NOT NULL DEFAULT 0,
    best_streak INTEGER NOT NULL DEFAULT 0,
    fastest_win_avg_ms INTEGER,
    topic_stats JSONB NOT NULL DEFAULT '{}'::jsonb,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

ALTER TABLE public.player_stats ENABLE ROW LEVEL SECURITY;

CREATE INDEX IF NOT EXISTS idx_match_summaries_h2h
    ON public.match_summaries (LEAST(player1_id, player2_id), GREATEST(player1_id, player2_id));

-- Backfill player_stats from existing players & historical finished matches
INSERT INTO public.player_stats (player_id)
SELECT id FROM public.players
ON CONFLICT (player_id) DO NOTHING;

WITH per_player_summary AS (
    SELECT
        p.id AS player_id,
        COUNT(ms.id)::INTEGER AS matches_played,
        COUNT(ms.id) FILTER (WHERE ms.winner_id = p.id)::INTEGER AS wins,
        COUNT(ms.id) FILTER (WHERE ms.winner_id IS NOT NULL AND ms.winner_id != p.id)::INTEGER AS losses,
        COUNT(ms.id) FILTER (WHERE ms.winner_id IS NULL)::INTEGER AS ties,
        COALESCE(SUM(CASE WHEN ms.player1_id = p.id THEN ms.player1_score ELSE ms.player2_score END), 0)::BIGINT AS total_points,
        MIN(CASE WHEN ms.winner_id = p.id AND (CASE WHEN ms.player1_id = p.id THEN ms.player1_avg_time_ms ELSE ms.player2_avg_time_ms END) > 0
            THEN (CASE WHEN ms.player1_id = p.id THEN ms.player1_avg_time_ms ELSE ms.player2_avg_time_ms END)
            ELSE NULL END)::INTEGER AS fastest_win_avg_ms
    FROM public.players p
    LEFT JOIN public.match_summaries ms ON ms.player1_id = p.id OR ms.player2_id = p.id
    GROUP BY p.id
),
per_player_answers AS (
    SELECT
        pa.player_id,
        COUNT(*)::INTEGER AS total_answered,
        COUNT(*) FILTER (WHERE pa.is_correct)::INTEGER AS total_correct
    FROM public.player_answers pa
    JOIN public.matches m ON m.id = pa.match_id AND m.status = 'finished'
    GROUP BY pa.player_id
),
per_player_streaks AS (
    SELECT
        sc.player_id,
        COALESCE(MAX(sc.current_streak), 0)::INTEGER AS best_streak
    FROM public.match_scores sc
    JOIN public.matches m ON m.id = sc.match_id AND m.status = 'finished'
    GROUP BY sc.player_id
),
per_player_topics AS (
    SELECT
        sub.player_id,
        jsonb_object_agg(
            sub.topic,
            jsonb_build_object('answered', sub.answered, 'correct', sub.correct)
        ) AS topic_stats
    FROM (
        SELECT
            pa.player_id,
            r.topic,
            COUNT(*)::INTEGER AS answered,
            COUNT(*) FILTER (WHERE pa.is_correct)::INTEGER AS correct
        FROM public.player_answers pa
        JOIN public.matches m ON m.id = pa.match_id AND m.status = 'finished'
        JOIN public.rooms r ON r.id = m.room_id
        GROUP BY pa.player_id, r.topic
    ) sub
    GROUP BY sub.player_id
)
UPDATE public.player_stats ps
SET
    matches_played = COALESCE(s.matches_played, 0),
    wins = COALESCE(s.wins, 0),
    losses = COALESCE(s.losses, 0),
    ties = COALESCE(s.ties, 0),
    total_points = COALESCE(s.total_points, 0),
    total_correct = COALESCE(a.total_correct, 0),
    total_answered = COALESCE(a.total_answered, 0),
    best_streak = COALESCE(st.best_streak, 0),
    fastest_win_avg_ms = s.fastest_win_avg_ms,
    topic_stats = COALESCE(t.topic_stats, '{}'::jsonb),
    updated_at = NOW()
FROM per_player_summary s
LEFT JOIN per_player_answers a ON a.player_id = s.player_id
LEFT JOIN per_player_streaks st ON st.player_id = s.player_id
LEFT JOIN per_player_topics t ON t.player_id = s.player_id
WHERE ps.player_id = s.player_id;

-- 3. Helper to update player_stats cleanly on match completion
CREATE OR REPLACE FUNCTION public._record_player_match_stats(
    p_player_id UUID,
    p_won BOOLEAN,
    p_lost BOOLEAN,
    p_tied BOOLEAN,
    p_score INTEGER,
    p_correct INTEGER,
    p_answered INTEGER,
    p_avg_time_ms INTEGER,
    p_best_streak INTEGER,
    p_topic TEXT
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_existing_topics JSONB;
    v_topic_obj JSONB;
    v_prev_ans INTEGER;
    v_prev_cor INTEGER;
    v_new_topics JSONB;
BEGIN
    INSERT INTO public.player_stats (player_id)
    VALUES (p_player_id)
    ON CONFLICT (player_id) DO NOTHING;

    SELECT topic_stats INTO v_existing_topics
    FROM public.player_stats
    WHERE player_id = p_player_id
    FOR UPDATE;

    v_topic_obj := COALESCE(v_existing_topics -> p_topic, '{"answered":0,"correct":0}'::jsonb);
    v_prev_ans := COALESCE((v_topic_obj ->> 'answered')::INTEGER, 0);
    v_prev_cor := COALESCE((v_topic_obj ->> 'correct')::INTEGER, 0);
    v_new_topics := jsonb_set(
        COALESCE(v_existing_topics, '{}'::jsonb),
        ARRAY[p_topic],
        jsonb_build_object(
            'answered', v_prev_ans + COALESCE(p_answered, 0),
            'correct', v_prev_cor + COALESCE(p_correct, 0)
        ),
        true
    );

    UPDATE public.player_stats
    SET
        matches_played = matches_played + 1,
        wins = wins + CASE WHEN p_won THEN 1 ELSE 0 END,
        losses = losses + CASE WHEN p_lost THEN 1 ELSE 0 END,
        ties = ties + CASE WHEN p_tied THEN 1 ELSE 0 END,
        total_points = total_points + COALESCE(p_score, 0),
        total_correct = total_correct + COALESCE(p_correct, 0),
        total_answered = total_answered + COALESCE(p_answered, 0),
        best_streak = GREATEST(best_streak, COALESCE(p_best_streak, 0)),
        fastest_win_avg_ms = CASE
            WHEN p_won AND COALESCE(p_answered, 0) > 0 AND COALESCE(p_avg_time_ms, 0) > 0
                THEN LEAST(COALESCE(fastest_win_avg_ms, p_avg_time_ms), p_avg_time_ms)
            ELSE fastest_win_avg_ms
        END,
        topic_stats = v_new_topics,
        updated_at = NOW()
    WHERE player_id = p_player_id;
END;
$$;

REVOKE ALL ON FUNCTION public._record_player_match_stats(UUID, BOOLEAN, BOOLEAN, BOOLEAN, INTEGER, INTEGER, INTEGER, INTEGER, INTEGER, TEXT) FROM PUBLIC, anon, authenticated;

-- 4. Update generate_match_summary trigger to maintain player_stats atomically
CREATE OR REPLACE FUNCTION public.generate_match_summary()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    p1_score INTEGER;
    p2_score INTEGER;
    p1_correct INTEGER;
    p2_correct INTEGER;
    p1_total INTEGER;
    p2_total INTEGER;
    p1_avg_time INTEGER;
    p2_avg_time INTEGER;
    p1_best_streak INTEGER;
    p2_best_streak INTEGER;
    total_duration INTEGER;
    winner UUID;
    v_topic TEXT;
    v_summary_id UUID;
BEGIN
    IF NEW.status = 'finished'
       AND OLD.status IS DISTINCT FROM 'finished'
       AND NEW.player2_id IS NOT NULL THEN

        SELECT
            COALESCE(SUM(ms.total_points), 0),
            COALESCE(SUM(CASE WHEN pa.is_correct THEN 1 ELSE 0 END), 0),
            COALESCE(COUNT(pa.id), 0),
            COALESCE(AVG(pa.time_taken_ms)::INTEGER, 0),
            COALESCE(MAX(ms.current_streak), 0)
        INTO p1_score, p1_correct, p1_total, p1_avg_time, p1_best_streak
        FROM public.player_answers pa
        LEFT JOIN public.match_scores ms
            ON ms.match_id = pa.match_id
           AND ms.player_id = pa.player_id
           AND ms.question_id = pa.question_id
        WHERE pa.match_id = NEW.id AND pa.player_id = NEW.player1_id;

        SELECT
            COALESCE(SUM(ms.total_points), 0),
            COALESCE(SUM(CASE WHEN pa.is_correct THEN 1 ELSE 0 END), 0),
            COALESCE(COUNT(pa.id), 0),
            COALESCE(AVG(pa.time_taken_ms)::INTEGER, 0),
            COALESCE(MAX(ms.current_streak), 0)
        INTO p2_score, p2_correct, p2_total, p2_avg_time, p2_best_streak
        FROM public.player_answers pa
        LEFT JOIN public.match_scores ms
            ON ms.match_id = pa.match_id
           AND ms.player_id = pa.player_id
           AND ms.question_id = pa.question_id
        WHERE pa.match_id = NEW.id AND pa.player_id = NEW.player2_id;

        IF NEW.forfeited_by IS NOT NULL THEN
            IF NEW.forfeited_by = NEW.player1_id THEN
                winner := NEW.player2_id;
            ELSE
                winner := NEW.player1_id;
            END IF;
        ELSIF p1_score > p2_score THEN
            winner := NEW.player1_id;
        ELSIF p2_score > p1_score THEN
            winner := NEW.player2_id;
        ELSIF p1_total > 0 AND p2_total > 0 AND p1_avg_time < p2_avg_time THEN
            winner := NEW.player1_id;
        ELSIF p1_total > 0 AND p2_total > 0 AND p2_avg_time < p1_avg_time THEN
            winner := NEW.player2_id;
        ELSE
            winner := NULL;
        END IF;

        total_duration := COALESCE(
            GREATEST(
                1,
                EXTRACT(EPOCH FROM (COALESCE(NEW.finished_at, NOW()) - COALESCE(NEW.started_at, NEW.created_at)))::INTEGER
            ),
            1
        );

        INSERT INTO public.match_summaries (
            match_id, winner_id, player1_id, player2_id,
            player1_score, player2_score,
            player1_accuracy, player2_accuracy,
            player1_avg_time_ms, player2_avg_time_ms,
            total_duration_seconds
        ) VALUES (
            NEW.id, winner, NEW.player1_id, NEW.player2_id,
            p1_score, p2_score,
            CASE WHEN p1_total > 0 THEN ROUND((p1_correct::DECIMAL / p1_total * 100), 2) ELSE 0 END,
            CASE WHEN p2_total > 0 THEN ROUND((p2_correct::DECIMAL / p2_total * 100), 2) ELSE 0 END,
            p1_avg_time, p2_avg_time,
            total_duration
        )
        ON CONFLICT (match_id) DO NOTHING
        RETURNING id INTO v_summary_id;

        IF v_summary_id IS NOT NULL THEN
            SELECT COALESCE(topic, 'General Knowledge') INTO v_topic
            FROM public.rooms
            WHERE id = NEW.room_id;

            PERFORM public._record_player_match_stats(
                NEW.player1_id,
                winner = NEW.player1_id,
                winner IS NOT NULL AND winner != NEW.player1_id,
                winner IS NULL,
                p1_score, p1_correct, p1_total, p1_avg_time, p1_best_streak, COALESCE(v_topic, 'General Knowledge')
            );

            PERFORM public._record_player_match_stats(
                NEW.player2_id,
                winner = NEW.player2_id,
                winner IS NOT NULL AND winner != NEW.player2_id,
                winner IS NULL,
                p2_score, p2_correct, p2_total, p2_avg_time, p2_best_streak, COALESCE(v_topic, 'General Knowledge')
            );
        END IF;
    END IF;

    RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.generate_match_summary() FROM PUBLIC, anon, authenticated;

-- 5. Profile Management RPCs
CREATE OR REPLACE FUNCTION public.ensure_and_get_player_profile(
    p_display_name TEXT DEFAULT NULL,
    p_player_id UUID DEFAULT NULL,
    p_player_secret UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_auth_uid UUID := auth.uid();
    v_player RECORD;
    v_secret UUID;
    v_stats RECORD;
    v_recent JSONB;
    v_resolved RECORD;
    v_clean_name TEXT := NULLIF(btrim(COALESCE(p_display_name, '')), '');
BEGIN
    IF p_player_id IS NOT NULL THEN
        BEGIN
            PERFORM public._assert_player_caller(p_player_id, p_player_secret);
            SELECT * INTO v_player FROM public.players WHERE id = p_player_id;
            IF FOUND THEN
                SELECT secret INTO v_secret FROM public.player_secrets WHERE player_id = v_player.id;
            END IF;
        EXCEPTION
            WHEN OTHERS THEN
                v_player := NULL;
        END;
    END IF;

    IF v_player IS NULL AND v_auth_uid IS NOT NULL THEN
        SELECT * INTO v_player FROM public.players WHERE auth_id = v_auth_uid;
        IF FOUND THEN
            INSERT INTO public.player_secrets (player_id) VALUES (v_player.id) ON CONFLICT DO NOTHING;
            SELECT secret INTO v_secret FROM public.player_secrets WHERE player_id = v_player.id;
        END IF;
    END IF;

    IF v_player IS NULL THEN
        IF v_clean_name IS NULL OR char_length(v_clean_name) < 2 OR char_length(v_clean_name) > 30 THEN
            v_clean_name := 'Tavern Guest';
        END IF;

        SELECT r.player_id, r.player_secret INTO v_resolved
        FROM public._resolve_or_upsert_player(v_clean_name, NULL, NULL) r;

        SELECT * INTO v_player FROM public.players WHERE id = v_resolved.player_id;
        v_secret := v_resolved.player_secret;
    END IF;

    INSERT INTO public.player_stats (player_id)
    VALUES (v_player.id)
    ON CONFLICT (player_id) DO NOTHING;

    SELECT * INTO v_stats FROM public.player_stats WHERE player_id = v_player.id;

    SELECT COALESCE(jsonb_agg(row_obj ORDER BY created_at DESC), '[]'::jsonb)
    INTO v_recent
    FROM (
        SELECT
            ms.created_at,
            jsonb_build_object(
                'matchId', ms.match_id,
                'topic', COALESCE(r.topic, 'General Knowledge'),
                'difficulty', COALESCE(r.difficulty::TEXT, 'medium'),
                'myScore', CASE WHEN ms.player1_id = v_player.id THEN ms.player1_score ELSE ms.player2_score END,
                'oppScore', CASE WHEN ms.player1_id = v_player.id THEN ms.player2_score ELSE ms.player1_score END,
                'myAccuracy', CASE WHEN ms.player1_id = v_player.id THEN ms.player1_accuracy ELSE ms.player2_accuracy END,
                'myAvgTimeMs', CASE WHEN ms.player1_id = v_player.id THEN ms.player1_avg_time_ms ELSE ms.player2_avg_time_ms END,
                'opponentName', COALESCE(opp.display_name, 'Challenger'),
                'opponentAvatarId', COALESCE(opp.avatar_id, 'swords'),
                'opponentFrameId', COALESCE(opp.frame_id, 'brass'),
                'result', CASE
                    WHEN ms.winner_id = v_player.id THEN 'win'
                    WHEN ms.winner_id IS NULL THEN 'tie'
                    ELSE 'loss'
                END,
                'createdAt', ms.created_at
            ) AS row_obj
        FROM public.match_summaries ms
        JOIN public.matches m ON m.id = ms.match_id
        LEFT JOIN public.rooms r ON r.id = m.room_id
        LEFT JOIN public.players opp ON opp.id = (CASE WHEN ms.player1_id = v_player.id THEN ms.player2_id ELSE ms.player1_id END)
        WHERE ms.player1_id = v_player.id OR ms.player2_id = v_player.id
        ORDER BY ms.created_at DESC
        LIMIT 15
    ) rec;

    RETURN jsonb_build_object(
        'success', true,
        'playerId', v_player.id,
        'playerSecret', v_secret,
        'profile', jsonb_build_object(
            'id', v_player.id,
            'displayName', v_player.display_name,
            'avatarId', v_player.avatar_id,
            'frameId', v_player.frame_id,
            'titleId', v_player.title_id,
            'tableTheme', v_player.table_theme
        ),
        'stats', jsonb_build_object(
            'matchesPlayed', COALESCE(v_stats.matches_played, 0),
            'wins', COALESCE(v_stats.wins, 0),
            'losses', COALESCE(v_stats.losses, 0),
            'ties', COALESCE(v_stats.ties, 0),
            'totalPoints', COALESCE(v_stats.total_points, 0),
            'totalCorrect', COALESCE(v_stats.total_correct, 0),
            'totalAnswered', COALESCE(v_stats.total_answered, 0),
            'bestStreak', COALESCE(v_stats.best_streak, 0),
            'fastestWinAvgMs', v_stats.fastest_win_avg_ms,
            'topicStats', COALESCE(v_stats.topic_stats, '{}'::jsonb)
        ),
        'recentMatches', v_recent
    );
EXCEPTION
    WHEN OTHERS THEN
        RETURN jsonb_build_object('success', false, 'error', SQLERRM);
END;
$$;

CREATE OR REPLACE FUNCTION public.update_player_profile(
    p_player_id UUID,
    p_display_name TEXT,
    p_avatar_id TEXT,
    p_frame_id TEXT,
    p_title_id TEXT,
    p_table_theme TEXT,
    p_player_secret UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_clean_name TEXT := btrim(COALESCE(p_display_name, ''));
BEGIN
    PERFORM public._assert_player_caller(p_player_id, p_player_secret);

    IF char_length(v_clean_name) < 2 OR char_length(v_clean_name) > 30 THEN
        RETURN jsonb_build_object('success', false, 'error', 'Display name must be 2-30 characters');
    END IF;

    IF p_avatar_id NOT IN ('swords', 'owl', 'quill', 'chalice', 'crown', 'shield', 'torch', 'compass', 'dragon', 'rook') THEN
        RETURN jsonb_build_object('success', false, 'error', 'Invalid crest selection');
    END IF;

    IF p_frame_id NOT IN ('brass', 'silver', 'forest', 'burgundy', 'obsidian', 'royal_gold') THEN
        RETURN jsonb_build_object('success', false, 'error', 'Invalid frame selection');
    END IF;

    IF p_title_id NOT IN ('tavern_guest', 'ink_scholar', 'quickdraw', 'brass_duelist', 'grand_maester', 'night_owl', 'shieldbearer', 'dice_rogue') THEN
        RETURN jsonb_build_object('success', false, 'error', 'Invalid title selection');
    END IF;

    IF p_table_theme NOT IN ('mahogany', 'forest_felt', 'midnight_slate', 'royal_burgundy') THEN
        RETURN jsonb_build_object('success', false, 'error', 'Invalid table felt selection');
    END IF;

    UPDATE public.players
    SET
        display_name = v_clean_name,
        avatar_id = p_avatar_id,
        frame_id = p_frame_id,
        title_id = p_title_id,
        table_theme = p_table_theme,
        updated_at = NOW()
    WHERE id = p_player_id;

    RETURN jsonb_build_object(
        'success', true,
        'profile', jsonb_build_object(
            'id', p_player_id,
            'displayName', v_clean_name,
            'avatarId', p_avatar_id,
            'frameId', p_frame_id,
            'titleId', p_title_id,
            'tableTheme', p_table_theme
        )
    );
EXCEPTION
    WHEN OTHERS THEN
        RETURN jsonb_build_object('success', false, 'error', SQLERRM);
END;
$$;

-- 6. Extend create_room_and_match with host table_theme
DROP FUNCTION IF EXISTS public.create_room_and_match(TEXT, TEXT, difficulty_level, INTEGER, INTEGER, UUID, UUID);

CREATE OR REPLACE FUNCTION public.create_room_and_match(
    p_display_name TEXT,
    p_topic TEXT,
    p_difficulty difficulty_level,
    p_question_count INTEGER,
    p_time_per_question INTEGER,
    p_player_id UUID DEFAULT NULL,
    p_player_secret UUID DEFAULT NULL,
    p_table_theme TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_player_id UUID;
    v_player_secret UUID;
    v_recent_count INTEGER;
    v_code TEXT;
    v_room_id UUID;
    v_match_id UUID;
    v_attempt INTEGER := 0;
    v_table_theme TEXT;
BEGIN
    IF p_topic NOT IN ('General Knowledge', 'Science', 'History', 'Pop Culture', 'Sports') THEN
        RETURN jsonb_build_object('success', false, 'error', 'Invalid trivia topic');
    END IF;

    IF p_question_count NOT IN (5, 10, 15) THEN
        RETURN jsonb_build_object('success', false, 'error', 'Question count must be 5, 10, or 15');
    END IF;

    IF p_time_per_question NOT IN (10, 15, 20, 30) THEN
        RETURN jsonb_build_object('success', false, 'error', 'Time per question must be 10, 15, 20, or 30 seconds');
    END IF;

    SELECT r.player_id, r.player_secret
    INTO v_player_id, v_player_secret
    FROM public._resolve_or_upsert_player(p_display_name, p_player_id, p_player_secret) r;

    IF p_table_theme IS NOT NULL AND p_table_theme IN ('mahogany', 'forest_felt', 'midnight_slate', 'royal_burgundy') THEN
        v_table_theme := p_table_theme;
        UPDATE public.players SET table_theme = v_table_theme WHERE id = v_player_id;
    ELSE
        SELECT COALESCE(table_theme, 'mahogany') INTO v_table_theme FROM public.players WHERE id = v_player_id;
    END IF;

    SELECT COUNT(*) INTO v_recent_count
    FROM public.rooms
    WHERE host_id = v_player_id
      AND created_at >= NOW() - INTERVAL '1 hour';

    IF v_recent_count >= 10 THEN
        RETURN jsonb_build_object('success', false, 'error', 'Rate limit exceeded: Maximum 10 rooms hosted per hour');
    END IF;

    WHILE v_attempt < 10 LOOP
        v_attempt := v_attempt + 1;
        v_code := public._generate_room_code();
        BEGIN
            INSERT INTO public.rooms (code, host_id, topic, difficulty, question_count, time_per_question, table_theme)
            VALUES (v_code, v_player_id, p_topic, p_difficulty, p_question_count, p_time_per_question, v_table_theme)
            RETURNING id INTO v_room_id;
            EXIT;
        EXCEPTION
            WHEN unique_violation THEN
                v_room_id := NULL;
        END;
    END LOOP;

    IF v_room_id IS NULL THEN
        RETURN jsonb_build_object('success', false, 'error', 'Failed to allocate unique room code');
    END IF;

    INSERT INTO public.matches (room_id, player1_id, status)
    VALUES (v_room_id, v_player_id, 'waiting')
    RETURNING id INTO v_match_id;

    RETURN jsonb_build_object(
        'success', true,
        'roomCode', v_code,
        'matchId', v_match_id,
        'playerId', v_player_id,
        'playerSecret', v_player_secret,
        'roomSettings', jsonb_build_object(
            'topic', p_topic,
            'difficulty', p_difficulty,
            'questionCount', p_question_count,
            'timePerQuestion', p_time_per_question,
            'tableTheme', v_table_theme
        )
    );
EXCEPTION
    WHEN OTHERS THEN
        RETURN jsonb_build_object('success', false, 'error', SQLERRM);
END;
$$;

-- 7. Update join_and_setup_match (defer Q1 server timer until VS Splash finishes; return cosmetics & H2H)
CREATE OR REPLACE FUNCTION public.join_and_setup_match(
    p_room_code TEXT,
    p_display_name TEXT,
    p_player_id UUID DEFAULT NULL,
    p_player_secret UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_clean_code TEXT := upper(regexp_replace(COALESCE(p_room_code, ''), '[^A-Za-z0-9]', '', 'g'));
    v_player2_id UUID;
    v_player2_secret UUID;
    v_room RECORD;
    v_match RECORD;
    v_host RECORD;
    v_guest RECORD;
    v_selected_ids UUID[] := ARRAY[]::UUID[];
    v_extra_ids UUID[];
    v_needed INTEGER;
    v_now TIMESTAMPTZ := NOW();
    v_questions_json JSONB;
    v_my_wins INTEGER := 0;
    v_opp_wins INTEGER := 0;
    v_ties INTEGER := 0;
BEGIN
    IF char_length(v_clean_code) != 6 THEN
        RETURN jsonb_build_object('success', false, 'error', 'Room code must be 6 characters');
    END IF;

    SELECT * INTO v_room FROM public.rooms WHERE code = v_clean_code;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', false, 'error', 'Room not found');
    END IF;

    IF v_room.expires_at < v_now THEN
        RETURN jsonb_build_object('success', false, 'error', 'Room has expired');
    END IF;

    SELECT r.player_id, r.player_secret
    INTO v_player2_id, v_player2_secret
    FROM public._resolve_or_upsert_player(p_display_name, p_player_id, p_player_secret) r;

    SELECT * INTO v_match
    FROM public.matches
    WHERE room_id = v_room.id
    FOR UPDATE;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', false, 'error', 'Match not found');
    END IF;

    IF v_match.player1_id = v_player2_id THEN
        RETURN jsonb_build_object('success', false, 'error', 'You are already hosting this table');
    END IF;

    IF v_match.status != 'waiting' THEN
        RETURN jsonb_build_object('success', false, 'error', format('Cannot join: match is %s', v_match.status));
    END IF;

    IF v_match.player2_id IS NOT NULL THEN
        RETURN jsonb_build_object('success', false, 'error', 'Room is full');
    END IF;

    SELECT COALESCE(ARRAY_AGG(id), ARRAY[]::UUID[]) INTO v_selected_ids
    FROM (
        SELECT id FROM public.questions
        WHERE topic = v_room.topic AND difficulty = v_room.difficulty
        ORDER BY RANDOM()
        LIMIT v_room.question_count
    ) t1;

    v_needed := v_room.question_count - COALESCE(CARDINALITY(v_selected_ids), 0);
    IF v_needed > 0 THEN
        SELECT COALESCE(ARRAY_AGG(id), ARRAY[]::UUID[]) INTO v_extra_ids
        FROM (
            SELECT id FROM public.questions
            WHERE topic = v_room.topic AND NOT (id = ANY(v_selected_ids))
            ORDER BY RANDOM()
            LIMIT v_needed
        ) t2;
        v_selected_ids := v_selected_ids || v_extra_ids;
    END IF;

    v_needed := v_room.question_count - COALESCE(CARDINALITY(v_selected_ids), 0);
    IF v_needed > 0 THEN
        SELECT COALESCE(ARRAY_AGG(id), ARRAY[]::UUID[]) INTO v_extra_ids
        FROM (
            SELECT id FROM public.questions
            WHERE NOT (id = ANY(v_selected_ids))
            ORDER BY RANDOM()
            LIMIT v_needed
        ) t3;
        v_selected_ids := v_selected_ids || v_extra_ids;
    END IF;

    IF COALESCE(CARDINALITY(v_selected_ids), 0) < v_room.question_count THEN
        RETURN jsonb_build_object('success', false, 'error', 'Insufficient questions in database', 'code', 'INSUFFICIENT_QUESTIONS', 'topic', v_room.topic, 'difficulty', v_room.difficulty);
    END IF;

    UPDATE public.matches
    SET player2_id = v_player2_id,
        status = 'active',
        started_at = v_now,
        updated_at = v_now
    WHERE id = v_match.id;

    INSERT INTO public.match_questions (match_id, question_id, question_order, started_at)
    SELECT
        v_match.id,
        u.q_id,
        u.ord::INTEGER,
        CASE WHEN u.ord = 1 THEN v_now ELSE NULL END
    FROM UNNEST(v_selected_ids) WITH ORDINALITY AS u(q_id, ord);

    -- Note: player_question_starts for Q1 is stamped by begin_arena_question after the 3s VS Splash

    SELECT id, display_name, avatar_id, frame_id, title_id INTO v_host FROM public.players WHERE id = v_match.player1_id;
    SELECT id, display_name, avatar_id, frame_id, title_id INTO v_guest FROM public.players WHERE id = v_player2_id;

    SELECT
        COUNT(*) FILTER (WHERE winner_id = v_player2_id)::INTEGER,
        COUNT(*) FILTER (WHERE winner_id = v_match.player1_id)::INTEGER,
        COUNT(*) FILTER (WHERE winner_id IS NULL)::INTEGER
    INTO v_my_wins, v_opp_wins, v_ties
    FROM public.match_summaries
    WHERE LEAST(player1_id, player2_id) = LEAST(v_match.player1_id, v_player2_id)
      AND GREATEST(player1_id, player2_id) = GREATEST(v_match.player1_id, v_player2_id);

    SELECT COALESCE(
        jsonb_agg(
            jsonb_build_object(
                'question_order', mq.question_order,
                'id', q.id,
                'topic', q.topic,
                'difficulty', q.difficulty,
                'question_text', q.question_text,
                'options', q.options
            )
            ORDER BY mq.question_order ASC
        ),
        '[]'::JSONB
    )
    INTO v_questions_json
    FROM public.match_questions mq
    JOIN public.questions q ON q.id = mq.question_id
    WHERE mq.match_id = v_match.id;

    RETURN jsonb_build_object(
        'success', true,
        'matchId', v_match.id,
        'playerId', v_player2_id,
        'playerSecret', v_player2_secret,
        'self', jsonb_build_object(
            'id', v_guest.id,
            'displayName', COALESCE(v_guest.display_name, 'Guest'),
            'avatarId', COALESCE(v_guest.avatar_id, 'swords'),
            'frameId', COALESCE(v_guest.frame_id, 'brass'),
            'titleId', COALESCE(v_guest.title_id, 'tavern_guest')
        ),
        'opponent', jsonb_build_object(
            'id', v_match.player1_id,
            'displayName', COALESCE(v_host.display_name, 'Host'),
            'avatarId', COALESCE(v_host.avatar_id, 'swords'),
            'frameId', COALESCE(v_host.frame_id, 'brass'),
            'titleId', COALESCE(v_host.title_id, 'tavern_guest')
        ),
        'h2h', jsonb_build_object(
            'myWins', COALESCE(v_my_wins, 0),
            'opponentWins', COALESCE(v_opp_wins, 0),
            'ties', COALESCE(v_ties, 0)
        ),
        'roomSettings', jsonb_build_object(
            'topic', v_room.topic,
            'difficulty', v_room.difficulty,
            'questionCount', v_room.question_count,
            'timePerQuestion', v_room.time_per_question,
            'tableTheme', COALESCE(v_room.table_theme, 'mahogany')
        ),
        'questions', v_questions_json
    );
EXCEPTION
    WHEN OTHERS THEN
        RETURN jsonb_build_object('success', false, 'error', SQLERRM);
END;
$$;

-- 8. Begin Question Timer RPC (called as 3s VS Splash concludes)
CREATE OR REPLACE FUNCTION public.begin_arena_question(
    p_match_id UUID,
    p_player_id UUID,
    p_player_secret UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_match RECORD;
    v_room RECORD;
    v_answered INTEGER := 0;
    v_next_order INTEGER := 1;
    v_q_started_at TIMESTAMPTZ;
    v_elapsed_ms INTEGER := 0;
BEGIN
    PERFORM public._assert_player_caller(p_player_id, p_player_secret);

    SELECT * INTO v_match FROM public.matches WHERE id = p_match_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', false, 'error', 'Match not found');
    END IF;

    IF v_match.player1_id != p_player_id AND (v_match.player2_id IS NULL OR v_match.player2_id != p_player_id) THEN
        RETURN jsonb_build_object('success', false, 'error', 'Unauthorized match access');
    END IF;

    IF v_match.status != 'active' THEN
        RETURN jsonb_build_object('success', false, 'error', 'Match is not active');
    END IF;

    SELECT * INTO v_room FROM public.rooms WHERE id = v_match.room_id;

    SELECT COUNT(*)::INTEGER INTO v_answered
    FROM public.player_answers
    WHERE match_id = p_match_id AND player_id = p_player_id;

    v_next_order := LEAST(v_answered + 1, v_room.question_count);

    INSERT INTO public.player_question_starts (match_id, player_id, question_order, started_at)
    VALUES (p_match_id, p_player_id, v_next_order, NOW())
    ON CONFLICT DO NOTHING;

    SELECT started_at INTO v_q_started_at
    FROM public.player_question_starts
    WHERE match_id = p_match_id AND player_id = p_player_id AND question_order = v_next_order;

    v_elapsed_ms := GREATEST(0, FLOOR(EXTRACT(EPOCH FROM (NOW() - COALESCE(v_q_started_at, NOW()))) * 1000)::INTEGER);

    RETURN jsonb_build_object(
        'success', true,
        'questionOrder', v_next_order,
        'questionElapsedMs', v_elapsed_ms
    );
EXCEPTION
    WHEN OTHERS THEN
        RETURN jsonb_build_object('success', false, 'error', SQLERRM);
END;
$$;

-- 9. Update get_match_arena_state to return cosmetics, H2H, host tableTheme & hasStartedQ1
DROP FUNCTION IF EXISTS public.get_match_arena_state(UUID, UUID, UUID);

CREATE OR REPLACE FUNCTION public.get_match_arena_state(
    p_match_id UUID,
    p_player_id UUID,
    p_player_secret UUID DEFAULT NULL,
    p_begin_question BOOLEAN DEFAULT TRUE
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_match RECORD;
    v_room RECORD;
    v_opp_id UUID;
    v_me RECORD;
    v_opp RECORD;
    v_my_score INTEGER := 0;
    v_opp_score INTEGER := 0;
    v_my_streak INTEGER := 0;
    v_opp_streak INTEGER := 0;
    v_my_answered INTEGER := 0;
    v_opp_answered INTEGER := 0;
    v_next_order INTEGER := 1;
    v_q_started_at TIMESTAMPTZ;
    v_q_elapsed_ms INTEGER := 0;
    v_has_started_q1 BOOLEAN := FALSE;
    v_my_wins INTEGER := 0;
    v_opp_wins INTEGER := 0;
    v_ties INTEGER := 0;
    v_questions_json JSONB;
BEGIN
    PERFORM public._assert_player_caller(p_player_id, p_player_secret);

    SELECT * INTO v_match FROM public.matches WHERE id = p_match_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', false, 'error', 'Match not found');
    END IF;

    IF v_match.player1_id != p_player_id AND (v_match.player2_id IS NULL OR v_match.player2_id != p_player_id) THEN
        RETURN jsonb_build_object('success', false, 'error', 'Unauthorized match access');
    END IF;

    SELECT * INTO v_room FROM public.rooms WHERE id = v_match.room_id;
    v_opp_id := CASE WHEN v_match.player1_id = p_player_id THEN v_match.player2_id ELSE v_match.player1_id END;

    SELECT id, display_name, avatar_id, frame_id, title_id INTO v_me FROM public.players WHERE id = p_player_id;
    IF v_opp_id IS NOT NULL THEN
        SELECT id, display_name, avatar_id, frame_id, title_id INTO v_opp FROM public.players WHERE id = v_opp_id;

        SELECT
            COUNT(*) FILTER (WHERE winner_id = p_player_id)::INTEGER,
            COUNT(*) FILTER (WHERE winner_id = v_opp_id)::INTEGER,
            COUNT(*) FILTER (WHERE winner_id IS NULL)::INTEGER
        INTO v_my_wins, v_opp_wins, v_ties
        FROM public.match_summaries
        WHERE LEAST(player1_id, player2_id) = LEAST(p_player_id, v_opp_id)
          AND GREATEST(player1_id, player2_id) = GREATEST(p_player_id, v_opp_id);
    END IF;

    SELECT
        COALESCE(SUM(total_points) FILTER (WHERE player_id = p_player_id), 0),
        COALESCE(SUM(total_points) FILTER (WHERE player_id = v_opp_id), 0)
    INTO v_my_score, v_opp_score
    FROM public.match_scores
    WHERE match_id = p_match_id;

    SELECT ms.current_streak INTO v_my_streak
    FROM public.match_scores ms
    JOIN public.match_questions mq ON mq.match_id = ms.match_id AND mq.question_id = ms.question_id
    WHERE ms.match_id = p_match_id AND ms.player_id = p_player_id
    ORDER BY mq.question_order DESC
    LIMIT 1;

    IF v_opp_id IS NOT NULL THEN
        SELECT ms.current_streak INTO v_opp_streak
        FROM public.match_scores ms
        JOIN public.match_questions mq ON mq.match_id = ms.match_id AND mq.question_id = ms.question_id
        WHERE ms.match_id = p_match_id AND ms.player_id = v_opp_id
        ORDER BY mq.question_order DESC
        LIMIT 1;
    END IF;

    SELECT
        COUNT(*) FILTER (WHERE player_id = p_player_id),
        COUNT(*) FILTER (WHERE player_id = v_opp_id)
    INTO v_my_answered, v_opp_answered
    FROM public.player_answers
    WHERE match_id = p_match_id;

    v_next_order := v_my_answered + 1;

    SELECT EXISTS (
        SELECT 1 FROM public.player_question_starts
        WHERE match_id = p_match_id AND player_id = p_player_id AND question_order = 1
    ) INTO v_has_started_q1;

    IF v_match.status = 'active' AND v_next_order <= v_room.question_count THEN
        IF p_begin_question OR v_my_answered > 0 OR v_has_started_q1 THEN
            INSERT INTO public.player_question_starts (match_id, player_id, question_order, started_at)
            VALUES (p_match_id, p_player_id, v_next_order, NOW())
            ON CONFLICT DO NOTHING;

            SELECT started_at INTO v_q_started_at
            FROM public.player_question_starts
            WHERE match_id = p_match_id
              AND player_id = p_player_id
              AND question_order = v_next_order;

            v_q_elapsed_ms := GREATEST(0, FLOOR(EXTRACT(EPOCH FROM (NOW() - COALESCE(v_q_started_at, NOW()))) * 1000)::INTEGER);
            v_has_started_q1 := TRUE;
        END IF;
    END IF;

    SELECT COALESCE(
        jsonb_agg(
            jsonb_build_object(
                'question_order', mq.question_order,
                'id', q.id,
                'topic', q.topic,
                'difficulty', q.difficulty,
                'question_text', q.question_text,
                'options', q.options
            )
            ORDER BY mq.question_order ASC
        ),
        '[]'::JSONB
    )
    INTO v_questions_json
    FROM public.match_questions mq
    JOIN public.questions q ON q.id = mq.question_id
    WHERE mq.match_id = p_match_id;

    RETURN jsonb_build_object(
        'success', true,
        'match', jsonb_build_object(
            'id', v_match.id,
            'status', v_match.status,
            'player1Id', v_match.player1_id,
            'player2Id', v_match.player2_id,
            'forfeitedBy', v_match.forfeited_by
        ),
        'roomSettings', jsonb_build_object(
            'topic', v_room.topic,
            'difficulty', v_room.difficulty,
            'questionCount', v_room.question_count,
            'timePerQuestion', v_room.time_per_question,
            'tableTheme', COALESCE(v_room.table_theme, 'mahogany')
        ),
        'players', jsonb_build_object(
            'myName', COALESCE(v_me.display_name, 'You'),
            'myAvatarId', COALESCE(v_me.avatar_id, 'swords'),
            'myFrameId', COALESCE(v_me.frame_id, 'brass'),
            'myTitleId', COALESCE(v_me.title_id, 'tavern_guest'),
            'opponentId', v_opp_id,
            'opponentName', COALESCE(v_opp.display_name, 'Opponent'),
            'opponentAvatarId', COALESCE(v_opp.avatar_id, 'swords'),
            'opponentFrameId', COALESCE(v_opp.frame_id, 'brass'),
            'opponentTitleId', COALESCE(v_opp.title_id, 'tavern_guest')
        ),
        'h2h', jsonb_build_object(
            'myWins', COALESCE(v_my_wins, 0),
            'opponentWins', COALESCE(v_opp_wins, 0),
            'ties', COALESCE(v_ties, 0)
        ),
        'scores', jsonb_build_object(
            'myScore', v_my_score,
            'opponentScore', v_opp_score,
            'myStreak', COALESCE(v_my_streak, 0),
            'opponentStreak', COALESCE(v_opp_streak, 0)
        ),
        'progress', jsonb_build_object(
            'myAnsweredCount', v_my_answered,
            'nextOrder', v_next_order,
            'opponentAnsweredCount', v_opp_answered,
            'opponentQuestionOrder', LEAST(v_opp_answered + 1, v_room.question_count),
            'questionElapsedMs', v_q_elapsed_ms,
            'hasStartedQ1', v_has_started_q1
        ),
        'questions', v_questions_json
    );
EXCEPTION
    WHEN OTHERS THEN
        RETURN jsonb_build_object('success', false, 'error', SQLERRM);
END;
$$;

-- 10. Update get_match_results to return player cosmetics & host tableTheme
CREATE OR REPLACE FUNCTION public.get_match_results(p_match_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_match RECORD;
    v_room RECORD;
    v_summary RECORD;
    v_p1 RECORD;
    v_p2 RECORD;
    v_p1_score INTEGER := 0;
    v_p2_score INTEGER := 0;
    v_p1_correct INTEGER := 0;
    v_p2_correct INTEGER := 0;
    v_p1_total INTEGER := 0;
    v_p2_total INTEGER := 0;
    v_p1_avg INTEGER := 0;
    v_p2_avg INTEGER := 0;
    v_winner UUID;
    v_duration INTEGER := 1;
BEGIN
    SELECT * INTO v_match FROM public.matches WHERE id = p_match_id;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', false, 'error', 'Match not found');
    END IF;

    SELECT * INTO v_room FROM public.rooms WHERE id = v_match.room_id;
    SELECT id, display_name, avatar_id, frame_id, title_id INTO v_p1 FROM public.players WHERE id = v_match.player1_id;
    IF v_match.player2_id IS NOT NULL THEN
        SELECT id, display_name, avatar_id, frame_id, title_id INTO v_p2 FROM public.players WHERE id = v_match.player2_id;
    END IF;

    SELECT * INTO v_summary FROM public.match_summaries WHERE match_id = p_match_id;

    IF NOT FOUND THEN
        SELECT
            COALESCE(SUM(ms.total_points), 0),
            COALESCE(SUM(CASE WHEN pa.is_correct THEN 1 ELSE 0 END), 0),
            COALESCE(COUNT(pa.id), 0),
            COALESCE(AVG(pa.time_taken_ms)::INTEGER, 0)
        INTO v_p1_score, v_p1_correct, v_p1_total, v_p1_avg
        FROM public.player_answers pa
        LEFT JOIN public.match_scores ms
            ON ms.match_id = pa.match_id AND ms.player_id = pa.player_id AND ms.question_id = pa.question_id
        WHERE pa.match_id = p_match_id AND pa.player_id = v_match.player1_id;

        IF v_match.player2_id IS NOT NULL THEN
            SELECT
                COALESCE(SUM(ms.total_points), 0),
                COALESCE(SUM(CASE WHEN pa.is_correct THEN 1 ELSE 0 END), 0),
                COALESCE(COUNT(pa.id), 0),
                COALESCE(AVG(pa.time_taken_ms)::INTEGER, 0)
            INTO v_p2_score, v_p2_correct, v_p2_total, v_p2_avg
            FROM public.player_answers pa
            LEFT JOIN public.match_scores ms
                ON ms.match_id = pa.match_id AND ms.player_id = pa.player_id AND ms.question_id = pa.question_id
            WHERE pa.match_id = p_match_id AND pa.player_id = v_match.player2_id;
        END IF;

        IF v_match.forfeited_by IS NOT NULL THEN
            v_winner := CASE WHEN v_match.forfeited_by = v_match.player1_id THEN v_match.player2_id ELSE v_match.player1_id END;
        ELSIF v_p1_score > v_p2_score THEN
            v_winner := v_match.player1_id;
        ELSIF v_p2_score > v_p1_score THEN
            v_winner := v_match.player2_id;
        ELSIF v_p1_total > 0 AND v_p2_total > 0 AND v_p1_avg < v_p2_avg THEN
            v_winner := v_match.player1_id;
        ELSIF v_p1_total > 0 AND v_p2_total > 0 AND v_p2_avg < v_p1_avg THEN
            v_winner := v_match.player2_id;
        ELSE
            v_winner := NULL;
        END IF;

        v_duration := COALESCE(
            GREATEST(1, EXTRACT(EPOCH FROM (COALESCE(v_match.finished_at, NOW()) - COALESCE(v_match.started_at, v_match.created_at)))::INTEGER),
            1
        );

        RETURN jsonb_build_object(
            'success', true,
            'summary', jsonb_build_object(
                'id', ('dynamic-' || p_match_id::TEXT),
                'match_id', p_match_id,
                'winner_id', v_winner,
                'player1_id', v_match.player1_id,
                'player2_id', v_match.player2_id,
                'player1_score', v_p1_score,
                'player2_score', v_p2_score,
                'player1_accuracy', CASE WHEN v_p1_total > 0 THEN ROUND((v_p1_correct::DECIMAL / v_p1_total * 100), 2) ELSE 0 END,
                'player2_accuracy', CASE WHEN v_p2_total > 0 THEN ROUND((v_p2_correct::DECIMAL / v_p2_total * 100), 2) ELSE 0 END,
                'player1_avg_time_ms', v_p1_avg,
                'player2_avg_time_ms', v_p2_avg,
                'total_duration_seconds', v_duration,
                'created_at', NOW()
            ),
            'player1', jsonb_build_object(
                'id', v_p1.id,
                'display_name', COALESCE(v_p1.display_name, 'Host'),
                'avatar_id', COALESCE(v_p1.avatar_id, 'swords'),
                'frame_id', COALESCE(v_p1.frame_id, 'brass'),
                'title_id', COALESCE(v_p1.title_id, 'tavern_guest')
            ),
            'player2', CASE WHEN v_p2.id IS NOT NULL THEN jsonb_build_object(
                'id', v_p2.id,
                'display_name', COALESCE(v_p2.display_name, 'Guest'),
                'avatar_id', COALESCE(v_p2.avatar_id, 'swords'),
                'frame_id', COALESCE(v_p2.frame_id, 'brass'),
                'title_id', COALESCE(v_p2.title_id, 'tavern_guest')
            ) ELSE NULL END,
            'roomSettings', jsonb_build_object(
                'topic', v_room.topic,
                'difficulty', v_room.difficulty,
                'questionCount', v_room.question_count,
                'timePerQuestion', v_room.time_per_question,
                'tableTheme', COALESCE(v_room.table_theme, 'mahogany')
            ),
            'forfeitedBy', v_match.forfeited_by,
            'forfeitReason', v_match.forfeit_reason,
            'matchStatus', v_match.status
        );
    END IF;

    RETURN jsonb_build_object(
        'success', true,
        'summary', jsonb_build_object(
            'id', v_summary.id,
            'match_id', v_summary.match_id,
            'winner_id', v_summary.winner_id,
            'player1_id', v_summary.player1_id,
            'player2_id', v_summary.player2_id,
            'player1_score', v_summary.player1_score,
            'player2_score', v_summary.player2_score,
            'player1_accuracy', v_summary.player1_accuracy,
            'player2_accuracy', v_summary.player2_accuracy,
            'player1_avg_time_ms', v_summary.player1_avg_time_ms,
            'player2_avg_time_ms', v_summary.player2_avg_time_ms,
            'total_duration_seconds', v_summary.total_duration_seconds,
            'created_at', v_summary.created_at
        ),
        'player1', jsonb_build_object(
            'id', v_p1.id,
            'display_name', COALESCE(v_p1.display_name, 'Host'),
            'avatar_id', COALESCE(v_p1.avatar_id, 'swords'),
            'frame_id', COALESCE(v_p1.frame_id, 'brass'),
            'title_id', COALESCE(v_p1.title_id, 'tavern_guest')
        ),
        'player2', CASE WHEN v_p2.id IS NOT NULL THEN jsonb_build_object(
            'id', v_p2.id,
            'display_name', COALESCE(v_p2.display_name, 'Guest'),
            'avatar_id', COALESCE(v_p2.avatar_id, 'swords'),
            'frame_id', COALESCE(v_p2.frame_id, 'brass'),
            'title_id', COALESCE(v_p2.title_id, 'tavern_guest')
        ) ELSE NULL END,
        'roomSettings', jsonb_build_object(
            'topic', v_room.topic,
            'difficulty', v_room.difficulty,
            'questionCount', v_room.question_count,
            'timePerQuestion', v_room.time_per_question,
            'tableTheme', COALESCE(v_room.table_theme, 'mahogany')
        ),
        'forfeitedBy', v_match.forfeited_by,
        'forfeitReason', v_match.forfeit_reason,
        'matchStatus', v_match.status
    );
END;
$$;

-- 11. Explicit RPC Execution Grants
GRANT EXECUTE ON FUNCTION public.ensure_and_get_player_profile(TEXT, UUID, UUID) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.update_player_profile(UUID, TEXT, TEXT, TEXT, TEXT, TEXT, UUID) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.create_room_and_match(TEXT, TEXT, difficulty_level, INTEGER, INTEGER, UUID, UUID, TEXT) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.join_and_setup_match(TEXT, TEXT, UUID, UUID) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.begin_arena_question(UUID, UUID, UUID) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.get_match_arena_state(UUID, UUID, UUID, BOOLEAN) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.get_match_results(UUID) TO anon, authenticated, service_role;

-- Fix live in-match Realtime score sync (RLS without leaking players table) + authoritative score totals on submit_player_answer
-- Expand topics from 13 to 15 with Comics and Marvel (90 questions each: 30 easy, 30 medium, 30 hard)

-- 1. Security-definer RLS helper for matches & match_scores (avoids anon/authenticated permission denied on players)
CREATE OR REPLACE FUNCTION public._rls_can_read_match(p_match_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
    SELECT (SELECT auth.uid()) IS NULL
        OR EXISTS (
            SELECT 1
            FROM public.matches m
            JOIN public.players p ON (p.id = m.player1_id OR p.id = m.player2_id)
            WHERE m.id = p_match_id
              AND p.auth_id = (SELECT auth.uid())
        );
$function$;

REVOKE ALL ON FUNCTION public._rls_can_read_match(UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public._rls_can_read_match(UUID) TO anon, authenticated, service_role;

DROP POLICY IF EXISTS "Participants or public session can read matches" ON public.matches;
CREATE POLICY "Participants or public session can read matches" ON public.matches
    FOR SELECT USING (
        (SELECT auth.uid()) IS NULL
        OR public._rls_can_read_match(id)
    );

DROP POLICY IF EXISTS "Participants or public session can read match scores" ON public.match_scores;
CREATE POLICY "Participants or public session can read match scores" ON public.match_scores
    FOR SELECT USING (
        (SELECT auth.uid()) IS NULL
        OR public._rls_can_read_match(match_id)
    );

-- 2. Update submit_player_answer to return cumulative match totals & scoreId cleanly
CREATE OR REPLACE FUNCTION public.submit_player_answer(
    p_match_id UUID,
    p_player_id UUID,
    p_question_id UUID,
    p_selected_answer_index INTEGER,
    p_time_taken_ms INTEGER,
    p_player_secret UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_match RECORD;
    v_room RECORD;
    v_opp_id UUID;
    v_question_order INTEGER;
    v_q_started_at TIMESTAMPTZ;
    v_existing_ans RECORD;
    v_existing_score RECORD;
    v_score_id UUID;
    v_my_total_score INTEGER := 0;
    v_opp_total_score INTEGER := 0;
    v_correct_answer_index INTEGER;
    v_explanation TEXT;
    v_effective_index INTEGER;
    v_is_correct BOOLEAN;
    v_base_points INTEGER := 0;
    v_time_bonus INTEGER := 0;
    v_streak_multiplier DECIMAL(3,2) := 1.0;
    v_total_points INTEGER := 0;
    v_current_streak INTEGER := 0;
    v_prev_streak INTEGER := 0;
    v_time_limit_ms INTEGER;
    v_server_elapsed_ms INTEGER;
    v_clamped_client_ms INTEGER;
    v_effective_time_ms INTEGER;
    v_p1_answers INTEGER := 0;
    v_p2_answers INTEGER := 0;
    v_match_complete BOOLEAN := false;
BEGIN
    PERFORM public._assert_player_caller(p_player_id, p_player_secret);

    IF p_selected_answer_index IS NULL OR p_selected_answer_index < -1 OR p_selected_answer_index > 3 THEN
        RETURN jsonb_build_object('success', false, 'error', 'Invalid answer index');
    END IF;

    SELECT * INTO v_match
    FROM public.matches
    WHERE id = p_match_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', false, 'error', 'Match not found');
    END IF;

    IF v_match.player1_id != p_player_id AND (v_match.player2_id IS NULL OR v_match.player2_id != p_player_id) THEN
        RETURN jsonb_build_object('success', false, 'error', 'Player is not in this match');
    END IF;

    v_opp_id := CASE WHEN v_match.player1_id = p_player_id THEN v_match.player2_id ELSE v_match.player1_id END;

    SELECT question_order INTO v_question_order
    FROM public.match_questions
    WHERE match_id = p_match_id AND question_id = p_question_id;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', false, 'error', 'Question does not belong to this match');
    END IF;

    SELECT * INTO v_room
    FROM public.rooms
    WHERE id = v_match.room_id;

    SELECT correct_answer_index, explanation
    INTO v_correct_answer_index, v_explanation
    FROM public.questions
    WHERE id = p_question_id;

    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', false, 'error', 'Question not found');
    END IF;

    SELECT * INTO v_existing_ans
    FROM public.player_answers
    WHERE match_id = p_match_id AND player_id = p_player_id AND question_id = p_question_id;

    IF FOUND THEN
        SELECT * INTO v_existing_score
        FROM public.match_scores
        WHERE match_id = p_match_id AND player_id = p_player_id AND question_id = p_question_id;

        SELECT
            COALESCE(SUM(total_points) FILTER (WHERE player_id = p_player_id), 0),
            COALESCE(SUM(total_points) FILTER (WHERE player_id = v_opp_id), 0)
        INTO v_my_total_score, v_opp_total_score
        FROM public.match_scores
        WHERE match_id = p_match_id;

        RETURN jsonb_build_object(
            'success', true,
            'alreadySubmitted', true,
            'isCorrect', v_existing_ans.is_correct,
            'correctAnswerIndex', v_correct_answer_index,
            'explanation', v_explanation,
            'scoreId', v_existing_score.id,
            'myTotalScore', v_my_total_score,
            'opponentTotalScore', v_opp_total_score,
            'score', jsonb_build_object(
                'basePoints', COALESCE(v_existing_score.base_points, 0),
                'timeBonus', COALESCE(v_existing_score.time_bonus, 0),
                'streakMultiplier', COALESCE(v_existing_score.streak_multiplier, 1.0),
                'totalPoints', COALESCE(v_existing_score.total_points, 0),
                'currentStreak', COALESCE(v_existing_score.current_streak, 0)
            ),
            'matchComplete', (v_match.status = 'finished')
        );
    END IF;

    IF v_match.status != 'active' THEN
        RETURN jsonb_build_object('success', false, 'error', 'Match is not active');
    END IF;

    SELECT started_at INTO v_q_started_at
    FROM public.player_question_starts
    WHERE match_id = p_match_id
      AND player_id = p_player_id
      AND question_order = v_question_order;

    IF v_q_started_at IS NULL THEN
        v_q_started_at := COALESCE(v_match.started_at, NOW());
    END IF;

    v_time_limit_ms := v_room.time_per_question * 1000;
    v_server_elapsed_ms := GREATEST(0, FLOOR(EXTRACT(EPOCH FROM (NOW() - v_q_started_at)) * 1000)::INTEGER);

    IF p_selected_answer_index = -1 OR v_server_elapsed_ms > (v_time_limit_ms + 2000) THEN
        v_effective_index := -1;
        v_is_correct := false;
        v_effective_time_ms := v_time_limit_ms;
    ELSE
        v_effective_index := p_selected_answer_index;
        v_is_correct := (v_effective_index = v_correct_answer_index);
        v_clamped_client_ms := GREATEST(0, LEAST(COALESCE(p_time_taken_ms, v_server_elapsed_ms), v_time_limit_ms));
        v_effective_time_ms := LEAST(
            v_time_limit_ms,
            GREATEST(v_clamped_client_ms, GREATEST(0, v_server_elapsed_ms - 500))
        );
    END IF;

    IF v_is_correct THEN
        v_base_points := 100;
        v_time_bonus := ROUND(((v_time_limit_ms - v_effective_time_ms)::NUMERIC / v_time_limit_ms::NUMERIC) * 50);

        SELECT ms.current_streak INTO v_prev_streak
        FROM public.match_scores ms
        JOIN public.match_questions mq ON mq.match_id = ms.match_id AND mq.question_id = ms.question_id
        WHERE ms.match_id = p_match_id AND ms.player_id = p_player_id
        ORDER BY mq.question_order DESC
        LIMIT 1;

        v_current_streak := COALESCE(v_prev_streak, 0) + 1;

        IF v_current_streak = 1 THEN
            v_streak_multiplier := 1.0;
        ELSIF v_current_streak = 2 THEN
            v_streak_multiplier := 1.1;
        ELSE
            v_streak_multiplier := 1.3;
        END IF;

        v_total_points := ROUND((v_base_points + v_time_bonus) * v_streak_multiplier);
    END IF;

    INSERT INTO public.player_answers (
        match_id, player_id, question_id,
        selected_answer_index, is_correct, time_taken_ms, submitted_at
    ) VALUES (
        p_match_id, p_player_id, p_question_id,
        v_effective_index, v_is_correct, v_effective_time_ms, NOW()
    );

    INSERT INTO public.match_scores (
        match_id, player_id, question_id,
        base_points, time_bonus, streak_multiplier,
        total_points, current_streak
    ) VALUES (
        p_match_id, p_player_id, p_question_id,
        v_base_points, v_time_bonus, v_streak_multiplier,
        v_total_points, v_current_streak
    )
    RETURNING id INTO v_score_id;

    SELECT
        COALESCE(SUM(total_points) FILTER (WHERE player_id = p_player_id), 0),
        COALESCE(SUM(total_points) FILTER (WHERE player_id = v_opp_id), 0)
    INTO v_my_total_score, v_opp_total_score
    FROM public.match_scores
    WHERE match_id = p_match_id;

    IF v_question_order < v_room.question_count THEN
        INSERT INTO public.player_question_starts (match_id, player_id, question_order, started_at)
        VALUES (p_match_id, p_player_id, v_question_order + 1, NOW())
        ON CONFLICT DO NOTHING;
    END IF;

    SELECT
        COUNT(*) FILTER (WHERE player_id = v_match.player1_id),
        COUNT(*) FILTER (WHERE player_id = v_match.player2_id)
    INTO v_p1_answers, v_p2_answers
    FROM public.player_answers
    WHERE match_id = p_match_id;

    IF v_p1_answers >= v_room.question_count AND v_p2_answers >= v_room.question_count THEN
        UPDATE public.matches
        SET status = 'finished',
            finished_at = NOW(),
            updated_at = NOW()
        WHERE id = p_match_id;
        v_match_complete := true;
    END IF;

    RETURN jsonb_build_object(
        'success', true,
        'isCorrect', v_is_correct,
        'timedOut', (v_effective_index = -1),
        'correctAnswerIndex', v_correct_answer_index,
        'explanation', v_explanation,
        'scoreId', v_score_id,
        'myTotalScore', v_my_total_score,
        'opponentTotalScore', v_opp_total_score,
        'score', jsonb_build_object(
            'basePoints', v_base_points,
            'timeBonus', v_time_bonus,
            'streakMultiplier', v_streak_multiplier,
            'totalPoints', v_total_points,
            'currentStreak', v_current_streak
        ),
        'matchComplete', v_match_complete
    );
EXCEPTION
    WHEN OTHERS THEN
        RETURN jsonb_build_object('success', false, 'error', SQLERRM);
END;
$function$;

-- 3. Allow Comics and Marvel in create_room_and_match (15 topics total)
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
SET search_path TO 'public', 'pg_temp'
AS $function$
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
    IF p_topic NOT IN (
        'General Knowledge', 'Science', 'History', 'Pop Culture', 'Sports',
        'Movies', 'TV Shows', 'Video Games', 'Music', 'Anime & Manga',
        'Mythology', 'Geography', 'Tech & Computing', 'Comics', 'Marvel'
    ) THEN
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
$function$;

INSERT INTO public.questions (topic, difficulty, question_text, options, correct_answer_index, explanation)
SELECT v.topic, v.difficulty::public.difficulty_level, v.question_text, v.options::jsonb, v.correct_answer_index, v.explanation
FROM (VALUES
    ('Comics', 'easy', 'Which crime-ridden metropolis do Batman and Alfred Pennyworth protect from villains like the Joker?', '["Metropolis","Gotham City","Central City","Star City"]', 1, 'Gotham City was first named in Batman #4 (1940), inspired by a New York City jeweler’s nickname.'),
    ('Comics', 'easy', 'Which glowing mineral from Superman’s destroyed homeworld Krypton weakens him and saps his powers?', '["Nth Metal","Vibranium","Kryptonite","Promethium"]', 2, 'Green Kryptonite debuted on The Adventures of Superman radio show before entering DC comic continuity.'),
    ('Comics', 'easy', 'What civilian alias does Wonder Woman commonly go by when living among mortals away from Themyscira?', '["Diana Prince","Selina Kyle","Kara Danvers","Lois Lane"]', 0, 'Princess Diana of Themyscira first adopted the name Diana Prince in Sensation Comics #1 (1942).'),
    ('Comics', 'easy', 'In Charles M. Schulz’s Peanuts comic strip, which imaginative beagle famously sleeps atop his red doghouse?', '["Odie","Marmaduke","Garfield","Snoopy"]', 3, 'Snoopy first appeared in Peanuts in October 1950 and later imagined himself a World War I Flying Ace.'),
    ('Comics', 'easy', 'Which lazy, lasagna-loving orange tabby cat created by Jim Davis despises Mondays?', '["Hobbes","Garfield","Felix","Heathcliff"]', 1, 'Garfield debuted in syndicated newspapers in 1978 alongside owner Jon Arbuckle and Odie.'),
    ('Comics', 'easy', 'In Superman lore, what futuristic city is home to the Daily Planet newspaper where Clark Kent works?', '["Gotham City","Central City","Metropolis","Star City"]', 2, 'Metropolis is protected by Superman and home to LexCorp and the Daily Planet.'),
    ('Comics', 'easy', 'Who is Bruce Wayne''s loyal butler and trusted confidant inside Wayne Manor and the Batcave?', '["James Gordon","Lucius Fox","Alfred Pennyworth","Harvey Bullock"]', 2, 'Alfred Pennyworth raised Bruce Wayne and maintains both Wayne Manor and the Batcave.'),
    ('Comics', 'easy', 'Which DC superheroine warrior hails from the hidden Amazonian island of Themyscira?', '["Supergirl","Black Canary","Zatanna","Wonder Woman"]', 3, 'Princess Diana of Themyscira wields the Lasso of Truth and indestructible bracelets.'),
    ('Comics', 'easy', 'Which DC hero rules the underwater realm of Atlantis and commands marine life with a trident?', '["Aquaman","Martian Manhunter","Cyborg","Hawkman"]', 0, 'Arthur Curry, known as Aquaman, bridges the surface world and Atlantis.'),
    ('Comics', 'easy', 'Which Batman foe dresses in green suits covered with question marks and leaves puzzles at crime scenes?', '["The Penguin","Two-Face","The Riddler","Bane"]', 2, 'Edward Nygma, alias The Riddler, prides himself on trying to outwit Batman intellectually.'),
    ('Comics', 'easy', 'In Teenage Mutant Ninja Turtles comics, which humanoid rat martial-arts master trains the four turtles?', '["Shredder","Splinter","Casey Jones","Krang"]', 1, 'Master Splinter guides Leonardo, Raphael, Donatello, and Michelangelo in ninjutsu.'),
    ('Comics', 'easy', 'Which colored power ring fuels Sinestro''s Corps in DC Comics through the power of fear?', '["Green","Yellow","Red","Blue"]', 1, 'Green rings draw on willpower, whereas Yellow rings weaponize fear across the cosmos.'),
    ('Comics', 'easy', 'Which beloved comic strip by Bill Watterson follows a six-year-old boy and his stuffed tiger?', '["Peanuts","FoxTrot","Calvin and Hobbes","Bloom County"]', 2, 'Calvin and Hobbes ran for ten years from 1985 to 1995 and remains deeply influential.'),
    ('Comics', 'easy', 'Which Gotham Police Commissioner summons Batman into the night sky using the Bat-Signal?', '["Harvey Dent","James Gordon","Renee Montoya","Rupert Thorne"]', 1, 'Commissioner James Gordon has served as Batman''s closest ally inside the GCPD since Detective Comics #27.'),
    ('Comics', 'easy', 'In Teen Titans comics, which acrobatic former sidekick to Batman originally leads the young hero team?', '["Robin","Beast Boy","Cyborg","Blue Beetle"]', 0, 'Dick Grayson led the Teen Titans as Robin before stepping out as Nightwing.'),
    ('Comics', 'easy', 'Who is the small, mustachioed Gaulish hero of French comics who outsmarts Roman legions alongside Obelix?', '["Tintin","Asterix","Lucky Luke","Iznogoud"]', 1, 'Created by Rene Goscinny and Albert Uderzo in 1959, Asterix relies on druid Getafix''s magic potion.'),
    ('Comics', 'easy', 'Which whip-wielding Gotham cat burglar frequently walks the line between Batman''s enemy and ally?', '["Poison Ivy","Harley Quinn","Catwoman","Talia al Ghul"]', 2, 'Selina Kyle debuted as Catwoman in Batman #1 in 1940.'),
    ('Comics', 'easy', 'What iconic gadget-packed crime-fighting vehicle speeds out of the Batcave?', '["Invisible Jet","Batmobile","Thanagarian Cruiser","Whirly-Bat"]', 1, 'The Batmobile has evolved from a red sedan in 1939 to armored turbine supercars.'),
    ('Comics', 'easy', 'Which cybernetically enhanced DC hero Victor Stone fights alongside both the Teen Titans and Justice League?', '["Blue Beetle","Steel","Cyborg","Red Tornado"]', 2, 'After a lab accident, Victor Stone''s body was rebuilt with Mother Box-derived cybernetics as Cyborg.'),
    ('Comics', 'easy', 'Which emerald-skinned Teen Titan can shape-shift into any animal from a hummingbird to a Tyrannosaurus rex?', '["Starfire","Raven","Beast Boy","Nightwing"]', 2, 'Garfield Logan became green and gained animal morphing powers after an illness cure.'),
    ('Comics', 'easy', 'In James O''Barr''s gothic comic The Crow, what bird guides Eric Draven back from the grave?', '["A raven","A crow","A barn owl","A vulture"]', 1, 'A supernatural crow acts as the link restoring Eric Draven to the land of the living.'),
    ('Comics', 'easy', 'What is the alter-ego of the DC comics character "Superman"?', '["Arthur Curry","Clark Kent","John Jones","Bruce Wayne"]', 1, 'Clark Kent is the correct answer.'),
    ('Comics', 'easy', 'According to their longtime nickname, what kind of "duo" are Batman & Robin?', '["Dangerous","Delirious","Dynamic","Dynastic"]', 2, 'Dynamic is the correct answer.'),
    ('Comics', 'easy', 'Which superhero is known for his super speed?', '["Superman","Batman","Flash","Spiderman"]', 2, 'Flash is the correct answer.'),
    ('Comics', 'easy', 'Who is the creator of the comic series "The Walking Dead"?', '["Malcolm Wheeler-Nicholson","Robert Crumb","Robert Kirkman","Stan Lee"]', 2, 'Robert Kirkman is the correct answer.'),
    ('Comics', 'easy', 'Which one of these superhero teams appears in the Invincible comics?', '["Teenage Mutant Ninja Turtles","Avengers","Guardians of the Globe","Justice League"]', 2, 'Guardians of the Globe is the correct answer.'),
    ('Comics', 'easy', 'Who is Batman?', '["Clark Kent","Bruce Wayne","Tony Stark","Barry Allen"]', 1, 'Bruce Wayne is the correct answer.'),
    ('Comics', 'easy', 'Which planet did Superman come from?', '["Starhaven","Avalon","Xolnar","Krypton"]', 3, 'Krypton is the correct answer.'),
    ('Comics', 'easy', 'What''s the race of Invincible''s father?', '["Kree","Viltrumite","Irken","Kryptonian"]', 1, 'Viltrumite is the correct answer.'),
    ('Comics', 'easy', 'The main six year old protagonist in Calvin and Hobbes is named after what theologian?', '["Phillip Calvin McGraw","John Calvin","Calvin Klein","Calvin Coolidge"]', 1, 'John Calvin is the correct answer.')
) AS v(topic, difficulty, question_text, options, correct_answer_index, explanation)
WHERE NOT EXISTS (
    SELECT 1 FROM public.questions q WHERE lower(q.question_text) = lower(v.question_text)
);

INSERT INTO public.questions (topic, difficulty, question_text, options, correct_answer_index, explanation)
SELECT v.topic, v.difficulty::public.difficulty_level, v.question_text, v.options::jsonb, v.correct_answer_index, v.explanation
FROM (VALUES
    ('Comics', 'medium', 'Which acclaimed British writer authored both Watchmen and V for Vendetta?', '["Frank Miller","Neil Gaiman","Alan Moore","Grant Morrison"]', 2, 'Alan Moore collaborated with artist Dave Gibbons on Watchmen and David Lloyd on V for Vendetta.'),
    ('Comics', 'medium', 'Which red-skinned, stone-handed paranormal investigator created by Mike Mignola works for the B.P.R.D.?', '["Spawn","Hellboy","John Constantine","Etrigan"]', 1, 'Hellboy debuted in 1993, raised by Professor Trevor Bruttenholm after being summoned in 1944.'),
    ('Comics', 'medium', 'Who is the young Belgian investigative reporter created by Hergé who travels the world with his terrier Snowy?', '["Asterix","Tintin","Corto Maltese","Lucky Luke"]', 1, 'The Adventures of Tintin began in 1929 and became one of Europe’s most translated comic series.'),
    ('Comics', 'medium', 'In DC Comics, which former Ferris Aircraft test pilot became Earth’s flagship Silver Age Green Lantern?', '["John Stewart","Guy Gardner","Kyle Rayner","Hal Jordan"]', 3, 'Hal Jordan inherited his power ring from dying alien Green Lantern Abin Sur in Showcase #22.'),
    ('Comics', 'medium', 'Which Image Comics series by Robert Kirkman and Ryan Ottley follows teenager Mark Grayson inheriting Viltrumite powers?', '["Invincible","The Walking Dead","Saga","Radiant Black"]', 0, 'Invincible ran for 144 issues before receiving an acclaimed animated adaptation.'),
    ('Comics', 'medium', 'In Watchmen, which masked vigilante wears a constantly shifting inkblot mask and keeps a gritty journal?', '["Nite Owl","The Comedian","Ozymandias","Rorschach"]', 3, 'Walter Kovacs took the name Rorschach from the symmetrical psychological inkblot tests on his mask.'),
    ('Comics', 'medium', 'After graduating from the role of Batman''s first Robin, what superhero identity did Dick Grayson adopt in Bludhaven?', '["Red Hood","Nightwing","Red Robin","Azrael"]', 1, 'Dick Grayson chose the name Nightwing inspired by a Kryptonian legend shared by Superman.'),
    ('Comics', 'medium', 'Which Vertigo comic by Brian K. Vaughan follows Yorick Brown as the lone surviving male human alongside his capuchin monkey?', '["Preacher","Y: The Last Man","Fables","100 Bullets"]', 1, 'Y: The Last Man follows Yorick and Ampersand traveling across a radically reshaped world.'),
    ('Comics', 'medium', 'Former Arkham Asylum psychiatrist Dr. Harleen Quinzel first debuted in 1992 under which villainous moniker?', '["Poison Ivy","Harley Quinn","Batgirl","Huntress"]', 1, 'Created by Paul Dini and Bruce Timm for Batman: The Animated Series, Harley quickly joined DC comics canon.'),
    ('Comics', 'medium', 'In Todd McFarlane''s Spawn, what was antihero Al Simmons''s profession before his murder and pact with Malebolgia?', '["Police detective","Government assassin / mercenary","Firefighter","Defense attorney"]', 1, 'Elite operative Al Simmons was betrayed by his superiors and returned to Earth as a Hellspawn.'),
    ('Comics', 'medium', 'Which monumental 1985 DC Comics crossover by Marv Wolfman and George Perez collapsed multiple Earths into one universe?', '["Kingdom Come","Crisis on Infinite Earths","Zero Hour","Flashpoint"]', 1, 'Crisis on Infinite Earths pitted heroes from every universe against the Anti-Monitor.'),
    ('Comics', 'medium', 'Which trenchcoat-wearing British occult detective first debuted in Alan Moore''s Saga of the Swamp Thing?', '["John Constantine","Doctor Fate","Zatara","Phantom Stranger"]', 0, 'John Constantine later starred in Vertigo''s flagship supernatural series Hellblazer.'),
    ('Comics', 'medium', 'Which 13-issue Batman mystery by Jeph Loeb and Tim Sale tracks a serial killer striking only on calendar holidays?', '["Batman: Hush","Batman: The Long Halloween","A Death in the Family","Batman: Knightfall"]', 1, 'The Long Halloween traces Gotham''s transition from traditional mob families to costumed supervillains.'),
    ('Comics', 'medium', 'In Robert Kirkman''s Invincible, what hero father turns out to be an undercover Viltrumite conqueror?', '["Allen the Alien","The Immortal","Omni-Man","Robot"]', 2, 'Nolan Grayson lives on Earth as Omni-Man before revealing his deadly Viltrum Empire mission.'),
    ('Comics', 'medium', 'Which 1996 painted alternate-future DC miniseries by Mark Waid and Alex Ross shows older Superman confronting reckless young metahumans?', '["The Dark Knight Strikes Again","Kingdom Come","DC: The New Frontier","All-Star Superman"]', 1, 'Alex Ross rendered every page of Kingdom Come in luminous gouache paintings.'),
    ('Comics', 'medium', 'Which Venom-enhanced tactician famously broke Bruce Wayne''s back in the 1993 Batman Knightfall storyline?', '["Ra''s al Ghul","Killer Croc","Bane","Deathstroke"]', 2, 'Bane exhausted Batman by releasing Arkham Asylum inmates across Gotham before attacking Wayne Manor.'),
    ('Comics', 'medium', 'Which Bill Willingham comic series follows exiled storybook characters like Bigby Wolf and Snow White in Fabletown?', '["Sandman","Fables","Locke & Key","Bone"]', 1, 'Published under Vertigo, Fables also inspired the acclaimed adventure game The Wolf Among Us.'),
    ('Comics', 'medium', 'Which Jeff Smith epic graphic novel tells of three goofy cousins—Fone, Phoney, and Smiley—lost in a mysterious fantasy valley?', '["Cerebus","Usagi Yojimbo","Bone","Mouse Guard"]', 2, 'Bone blends Walt Kelly-style slapstick cartooning with sweeping high-fantasy storytelling.'),
    ('Comics', 'medium', 'Who authored The Adventures of Tintin?', '["Hergé","E.P. Jacobs","Chic Young","Rin Tin Tin"]', 0, 'Hergé is the correct answer.'),
    ('Comics', 'medium', 'In the Hellboy universe, who founded the BPRD?', '["Benjamin Daimio","Trevor Bruttenholm","Johann Kraus","Kate Corrigan"]', 1, 'Trevor Bruttenholm is the correct answer.'),
    ('Comics', 'medium', 'What is Hellboy''s true name?', '["Anung Un Rama","Ogdru Jahad","Azzael","Right Hand of Doom"]', 0, 'Anung Un Rama is the correct answer.'),
    ('Comics', 'medium', 'Who wrote the Batman comic series "The Killing Joke"?', '["Frank Miller","Alan Moore","Jerry Siegel","Bill Finger"]', 1, 'Alan Moore is the correct answer.'),
    ('Comics', 'medium', 'Who is the second person to take up the mantle of Night Owl in the Watchmen graphic novel?', '["Adrian Veidt","Hollis Mason","Daniel Dreiberg","Nelson Gardner"]', 2, 'Daniel Dreiberg is the correct answer.'),
    ('Comics', 'medium', 'The stuffed tiger in Calvin and Hobbes is named after what philosopher?', '["John Hobbes","David Hobbes","Thomas Hobbes","Nathaniel Hobbes"]', 2, 'Thomas Hobbes is the correct answer.'),
    ('Comics', 'medium', 'Which "Green Arrow" sidekick commonly wears a baseball cap?', '["Black Canary","Roy Harper","Emiko Queen","Dick Grayson"]', 1, 'Roy Harper is the correct answer.'),
    ('Comics', 'medium', 'The success of DC Comics'' Swamp Thing, Sandman, and other books in a similar style, led to the creation of what new imprint in 1993?', '["New Universe","Impact","Vertigo","Red Circle"]', 2, 'Vertigo is the correct answer.'),
    ('Comics', 'medium', 'Which Batman sidekick is the son of Talia al Ghul?', '["Jason Todd","Tim Drake","Dick Grayson","Damian Wayne"]', 3, 'Damian Wayne is the correct answer.'),
    ('Comics', 'medium', 'What''s the name of Batman''s parents?', '["Todd & Mira","Jason & Sarah","Joey & Jackie","Thomas & Martha"]', 3, 'Thomas & Martha is the correct answer.'),
    ('Comics', 'medium', 'What was the name of the first Robin in the Batman comics?', '["Jason Todd","Tim Drake","Bruce Wayne","Dick Grayson"]', 3, 'Dick Grayson is the correct answer.'),
    ('Comics', 'medium', 'Who was the inspiration for Cuthbert Calculus in the Tintin series?', '["Jacques Piccard","Will Morris","Auguste Picard","J. Cecil Maby"]', 2, 'Auguste Picard is the correct answer.')
) AS v(topic, difficulty, question_text, options, correct_answer_index, explanation)
WHERE NOT EXISTS (
    SELECT 1 FROM public.questions q WHERE lower(q.question_text) = lower(v.question_text)
);

INSERT INTO public.questions (topic, difficulty, question_text, options, correct_answer_index, explanation)
SELECT v.topic, v.difficulty::public.difficulty_level, v.question_text, v.options::jsonb, v.correct_answer_index, v.explanation
FROM (VALUES
    ('Comics', 'hard', 'In Neil Gaiman’s The Sandman, what name is most commonly given to Dream of the Endless?', '["Destiny","Morpheus","Desire","Destruction"]', 1, 'Morpheus rules the Dreaming as one of the seven immortal siblings known as the Endless.'),
    ('Comics', 'hard', 'Which sprawling sci-fi comic series by Brian K. Vaughan and Fiona Staples stars winged Marko and horned Alana?', '["Paper Girls","Y: The Last Man","Saga","Descender"]', 2, 'Launched by Image Comics in 2012, Saga chronicles Hazel’s family surviving an endless galactic war.'),
    ('Comics', 'hard', 'Which landmark 1986 miniseries by Frank Miller depicts a 55-year-old Bruce Wayne coming out of retirement?', '["Batman: Year One","The Killing Joke","The Dark Knight Returns","A Death in the Family"]', 2, 'The Dark Knight Returns helped usher in darker, prestige storytelling across mainstream superhero comics.'),
    ('Comics', 'hard', 'Which creator-owned comic publisher was co-founded in 1992 by Todd McFarlane, Jim Lee, Rob Liefeld, and Erik Larsen?', '["Dark Horse Comics","Valiant Comics","Image Comics","IDW Publishing"]', 2, 'Image Comics allowed artists and writers to retain full copyright over Spawn, Savage Dragon, and WildC.A.T.s.'),
    ('Comics', 'hard', 'In Bryan Lee O’Malley’s Scott Pilgrim graphic novels, how many "Evil Exes" must Scott defeat to win Ramona’s heart?', '["Five","Seven","Nine","Twelve"]', 1, 'Gideon Graves leads the League of Seven Evil Exes across six volumes set in Toronto.'),
    ('Comics', 'hard', 'Which psychologist and polygraph pioneer co-created Wonder Woman in 1941?', '["Bob Kane","Jerry Siegel","William Moulton Marston","Gardner Fox"]', 2, 'William Moulton Marston inspired Wonder Woman''s Lasso of Truth through his lie-detection research.'),
    ('Comics', 'hard', 'Which writer revitalized DC horror series The Saga of the Swamp Thing in 1984 with ''The Anatomy Lesson'' before writing Watchmen?', '["Grant Morrison","Alan Moore","Neil Gaiman","Warren Ellis"]', 1, 'Alan Moore reimagined Alec Holland''s creature as a plant elemental housing Holland''s memories.'),
    ('Comics', 'hard', 'In Art Spiegelman''s Pulitzer Prize-winning graphic novel Maus, what animals represent Jewish prisoners in the allegory?', '["Cats","Pigs","Mice","Dogs"]', 2, 'Maus won a Special Award in Letters from the Pulitzer board in 1992.'),
    ('Comics', 'hard', 'In which 1938 ten-cent comic book issue did Superman make his world premiere?', '["Detective Comics #27","Action Comics #1","Adventure Comics #1","All-Star Comics #8"]', 1, 'Jerry Siegel and Joe Shuster''s Superman lifted a green car on the iconic cover of Action Comics #1.'),
    ('Comics', 'hard', 'Who co-created Batman alongside uncredited writer Bill Finger for Detective Comics #27 in 1939?', '["Bob Kane","Joe Shuster","Carmine Infantino","Neal Adams"]', 0, 'Bob Kane conceived the original sketch while Bill Finger shaped Gotham, Bruce Wayne, and Batman''s dark costume.'),
    ('Comics', 'hard', 'In Alan Moore and David Lloyd''s V for Vendetta, which 1605 English conspirator''s stylized mask does V wear?', '["Oliver Cromwell","Guy Fawkes","Wat Tyler","King James"]', 1, 'David Lloyd proposed framing V around Gunpowder Plot conspirator Guy Fawkes.'),
    ('Comics', 'hard', 'What self-regulatory US comic book censorship body operated from 1954 to combat moral panic over horror and crime titles?', '["Hays Code","Comics Code Authority","Graphic Novel Charter","Publishers Standards Seal"]', 1, 'Publishers founded the Comics Code Authority following Senate hearings and Fredric Wertham''s Seduction of the Innocent.'),
    ('Comics', 'hard', 'Which American writer-artist created both the black-and-white noir anthology Sin City and historical epic 300?', '["Frank Miller","Mike Mignola","Howard Chaykin","David Mazzucchelli"]', 0, 'Frank Miller won multiple Eisner Awards for Sin City''s high-contrast chiaroscuro artwork.'),
    ('Comics', 'hard', 'In The League of Extraordinary Gentlemen, which literary adventurer serves alongside Mina Murray, Captain Nemo, and Dr. Jekyll?', '["Sherlock Holmes","Allan Quatermain","Phileas Fogg","Dorian Gray"]', 1, 'H. Rider Haggard''s explorer Allan Quatermain joins Mina Murray''s Victorian team in Volume One.'),
    ('Comics', 'hard', 'Which Vertigo series by Garth Ennis and Steve Dillon follows Texas preacher Jesse Custer wielding the voice of Genesis?', '["Hellblazer","Preacher","The Boys","Transmetropolitan"]', 1, 'Jesse Custer searches literally across America alongside Cassidy and Tulip to hold God accountable.'),
    ('Comics', 'hard', 'In Will Eisner''s pioneering 1940s crime strip, which domino-masked detective operates from beneath Wildwood Cemetery?', '["The Shadow","The Phantom","The Spirit","The Question"]', 2, 'Presumed dead, criminologist Denny Colt fights crime anonymously as The Spirit.'),
    ('Comics', 'hard', 'Which acclaimed supernatural horror author wrote Locke & Key alongside artist Gabriel Rodriguez?', '["Brian K. Vaughan","Joe Hill","Jeff Lemire","Ed Brubaker"]', 1, 'Joe Hill created the Keyhouse mystery packed with reality-bending magical keys.'),
    ('Comics', 'hard', 'Which 1978 tenement story collection by Will Eisner helped popularize the modern term ''graphic novel'' on its cover?', '["A Contract with God","American Splendor","Jimmy Corrigan","From Hell"]', 0, 'Will Eisner pitched A Contract with God to mainstream book publishers as a graphic novel rather than a comic.'),
    ('Comics', 'hard', 'In Grant Morrison and Frank Quitely''s All-Star Superman, how many heroic labors does Superman complete before his predicted death?', '["Seven","Ten","Twelve","Twenty-four"]', 2, 'Echoing the Twelve Labors of Heracles, Superman settles cosmic and emotional affairs in twelve grand feats.'),
    ('Comics', 'hard', 'Which Vertigo cyberpunk satire by Warren Ellis stars gonzo journalist Spider Jerusalem battling corrupt politicians in ''The City''?', '["DMZ","Transmetropolitan","Global Frequency","Planetary"]', 1, 'Drawing inspiration from Hunter S. Thompson, Spider Jerusalem wears mismatched red-and-green live-shade glasses.'),
    ('Comics', 'hard', 'Which Iranian-French cartoonist wrote and illustrated her autobiographical memoir Persepolis about the 1979 Iranian Revolution?', '["Alison Bechdel","Marjane Satrapi","Lynda Barry","Phoebe Gloeckner"]', 1, 'Marjane Satrapi later co-directed the Oscar-nominated black-and-white animated adaptation of Persepolis.'),
    ('Comics', 'hard', 'In DC''s Flashpoint alternate timeline created when Barry Allen saves his mother, who becomes a grim Batman in Gotham?', '["Dick Grayson","Thomas Wayne","Jason Todd","Alfred Pennyworth"]', 1, 'In the Flashpoint timeline, young Bruce was shot in Crime Alley, driving father Thomas Wayne to become Batman.'),
    ('Comics', 'hard', 'When was the Garfield comic first published?', '["1988","1982","1973","1978"]', 3, '1978 is the correct answer.'),
    ('Comics', 'hard', 'Which pulp hero made appearances in Hellboy and BPRD comics before getting his own spin-off?', '["Lobster Johnson","Roger the Homunculus","The Wendigo","The Spider"]', 0, 'Lobster Johnson is the correct answer.'),
    ('Comics', 'hard', 'In what year did the first "The Walking Dead" comic come out?', '["2001","1999","2006","2003"]', 3, '2003 is the correct answer.'),
    ('Comics', 'hard', 'In the Hellboy universe, what was Abe Sapien''s birth name?', '["Langdon Everett Caul","Lord Baltimore","Sir Edward Grey","Landis Pope"]', 0, 'Langdon Everett Caul is the correct answer.'),
    ('Comics', 'hard', 'Which of the following rings from the DC Comics'' "Lantern Corps" are classified as Parasitic?', '["Yellow (Fear)","Indigo (Compassion)","White (Life)","Green (Willpower)"]', 1, 'Indigo (Compassion) is the correct answer.'),
    ('Comics', 'hard', 'When Batman trolls the online chat rooms, what alias does he use?', '["BWayne13","JonDoe297","BW1129","iAmBatman"]', 1, 'JonDoe297 is the correct answer.'),
    ('Comics', 'hard', 'In 1978, Superman teamed up with what celebrity, to defeat an alien invasion?', '["Mike Tyson","Arnold Schwarzenegger","Sylvester Stallone","Muhammad Ali"]', 3, 'Muhammad Ali is the correct answer.'),
    ('Comics', 'hard', 'What year was the first San Diego Comic-Con?', '["1985","1990","1970","2000"]', 2, '1970 is the correct answer.')
) AS v(topic, difficulty, question_text, options, correct_answer_index, explanation)
WHERE NOT EXISTS (
    SELECT 1 FROM public.questions q WHERE lower(q.question_text) = lower(v.question_text)
);

INSERT INTO public.questions (topic, difficulty, question_text, options, correct_answer_index, explanation)
SELECT v.topic, v.difficulty::public.difficulty_level, v.question_text, v.options::jsonb, v.correct_answer_index, v.explanation
FROM (VALUES
    ('Marvel', 'easy', 'What radioactive creature bites high school student Peter Parker to give him his abilities as Spider-Man?', '["A scorpion","A spider","A wasp","A beetle"]', 1, 'The bite gives Peter wall-crawling grip, proportional strength, agility, and danger-sensing spider-sense.'),
    ('Marvel', 'easy', 'Which billionaire engineer builds the first Iron Man armored suit powered by a miniature Arc Reactor?', '["Tony Stark","Bruce Banner","Reed Richards","Hank Pym"]', 0, 'Tony Stark first appeared as Iron Man in Tales of Suspense #39 in 1963.'),
    ('Marvel', 'easy', 'Which rare Wakandan metal makes up Captain America’s signature red, white, and blue circular shield?', '["Adamantium","Uru","Vibranium","Titanium"]', 2, 'Vibranium absorbs nearly all kinetic vibration and impact energy.'),
    ('Marvel', 'easy', 'Which nuclear physicist transforms into the towering green powerhouse known as the Hulk after gamma radiation exposure?', '["Matt Murdock","Stephen Strange","Scott Lang","Bruce Banner"]', 3, 'Dr. Bruce Banner originally transformed after shielding teenager Rick Jones from a gamma bomb test.'),
    ('Marvel', 'easy', 'Which Asgardian God of Thunder wields the enchanted hammer Mjolnir alongside the Avengers?', '["Loki","Thor","Odin","Heimdall"]', 1, 'Only those deemed worthy by Odin’s enchantment can lift Thor’s Uru-forged hammer.'),
    ('Marvel', 'easy', 'Which Guardian of the Galaxy is a cybernetically enhanced, sarcastic raccoon who loves heavy weaponry?', '["Groot","Rocket Raccoon","Cosmo","Howard the Duck"]', 1, 'Rocket Raccoon was first introduced in Marvel Preview #7 (1976) before becoming an MCU standout.'),
    ('Marvel', 'easy', 'Which tree-like Guardian of the Galaxy expresses almost every thought with just three words: ''I am Groot''?', '["Drax","Korg","Groot","Mantis"]', 2, 'Groot is a Flora colossus from Planet X whose subtle vocal inflections Rocket understands.'),
    ('Marvel', 'easy', 'Which green-skinned assassin raised by Thanos fights alongside Star-Lord as a Guardian of the Galaxy?', '["Nebula","Gamora","Valkyrie","Shuri"]', 1, 'Known as the deadliest woman in the galaxy, Gamora eventually turns against Thanos.'),
    ('Marvel', 'easy', 'In Black Panther, who is T''Challa''s brilliant sister who leads Wakanda''s technological design labs?', '["Okoye","Nakia","Shuri","Ramonda"]', 2, 'Princess Shuri engineers Wakanda''s vibranium suits, kinetic gauntlets, and medical breakthroughs.'),
    ('Marvel', 'easy', 'Which Norse god of mischief is Thor''s cunning adoptive brother and master of illusions?', '["Balder","Hela","Loki","Surtur"]', 2, 'Born a Frost Giant of Jotunheim, Loki Laufeyson frequently alternates between villain and reluctant ally.'),
    ('Marvel', 'easy', 'Which global espionage and defense agency operates airborne Helicarriers under Director Nick Fury?', '["S.W.O.R.D.","S.H.I.E.L.D.","HYDRA","A.I.M."]', 1, 'Nick Fury and S.H.I.E.L.D. assembled Earth''s Mightiest Heroes under the Avengers Initiative.'),
    ('Marvel', 'easy', 'Which wisecracking, red-suited mercenary Wade Wilson heals rapidly and constantly breaks the fourth wall?', '["Deadpool","Cable","Taskmaster","Bullseye"]', 0, 'Deadpool debuted in The New Mutants #98 (1991) by Fabian Nicieza and Rob Liefeld.'),
    ('Marvel', 'easy', 'Which founding telepathic leader runs the School for Gifted Youngsters to mentor young X-Men?', '["Magneto","Cyclops","Professor X (Charles Xavier)","Beast"]', 2, 'Professor Charles Xavier uses Cerebro at the Xavier Mansion to locate and guide mutants worldwide.'),
    ('Marvel', 'easy', 'What armored hero name does Air Force officer James Rhodes fight under alongside Iron Man?', '["Falcon","War Machine","Iron Fist","Sentry"]', 1, 'Rhodey pilots heavily weaponized Stark armor under the callsign War Machine.'),
    ('Marvel', 'easy', 'Which Marvel hero uses Pym Particles to shrink to insect scale and communicate with ants?', '["Wasp","Hawkeye","Ant-Man","Falcon"]', 2, 'Both original scientist Hank Pym and successor Scott Lang have fought as Ant-Man.'),
    ('Marvel', 'easy', 'Under what heroic codename does elite spy Natasha Romanoff fight with the Avengers?', '["Scarlet Witch","Black Widow","Mockingbird","Maria Hill"]', 1, 'Trained in the Red Room, Natasha Romanoff defected to become one of S.H.I.E.L.D.''s top operatives as Black Widow.'),
    ('Marvel', 'easy', 'Which sharpshooting Avengers archer is Clint Barton?', '["Falcon","Winter Soldier","Hawkeye","Quicksilver"]', 2, 'Hawkeye carries a quiver full of trick arrows ranging from explosive charges to grappling lines.'),
    ('Marvel', 'easy', 'Which shadowy organization uses the defiant motto ''Cut off one head, two more shall take its place''?', '["A.I.M.","The Hand","HYDRA","Ten Rings"]', 2, 'HYDRA secretly infiltrated S.H.I.E.L.D. for decades after World War II.'),
    ('Marvel', 'easy', 'Which mutant heroine Ororo Munroe manipulates lightning, wind, and weather across the skies?', '["Jean Grey","Storm","Rogue","Jubilee"]', 1, 'Debuting in Giant-Size X-Men #1 (1975), Storm became one of the team''s greatest field leaders.'),
    ('Marvel', 'easy', 'In the Fantastic Four, which rock-crusted hero Ben Grimm famously yells ''It''s clobberin'' time!''?', '["Human Torch","Mister Fantastic","The Thing","Colossus"]', 2, 'Cosmic rays transformed former pilot Ben Grimm into the orange rocky powerhouse The Thing.'),
    ('Marvel', 'easy', 'Which X-Men field commander fires destructive crimson optic blasts restrained only by ruby-quartz lenses?', '["Gambit","Cyclops","Havok","Bishop"]', 1, 'Scott Summers, codenamed Cyclops, has led the X-Men since their 1963 debut.'),
    ('Marvel', 'easy', 'After recovering Captain America''s wartime friend Bucky Barnes, under what name did HYDRA deploy him as an assassin?', '["Red Guardian","Winter Soldier","Crossbones","Taskmaster"]', 1, 'Kept in cryogenic stasis between missions, Bucky Barnes operated for decades as the Winter Soldier.'),
    ('Marvel', 'easy', 'Which black alien symbiote bonds with investigative journalist Eddie Brock to create a fanged antihero?', '["Carnage","Venom","Morbius","Riot"]', 1, 'Originally rejected by Spider-Man, the alien symbiote merged with Eddie Brock to become Venom.'),
    ('Marvel', 'easy', 'In Spider-Man stories, which New York newspaper is famously edited by boisterous J. Jonah Jameson?', '["Daily Planet","Daily Bugle","Gotham Gazette","New York Bulletin"]', 1, 'Peter Parker pays the rent by selling Spider-Man photos to Daily Bugle chief J. Jonah Jameson.'),
    ('Marvel', 'easy', 'Which 2019 blockbuster film concluded the MCU''s Infinity Saga with Captain America''s battle cry ''Avengers, assemble!''?', '["Avengers: Infinity War","Avengers: Endgame","Avengers: Age of Ultron","Captain America: Civil War"]', 1, 'Avengers: Endgame united every MCU corner against Thanos in a massive final showdown.'),
    ('Marvel', 'easy', 'What outlaw moniker does Earth-born space adventurer Peter Quill insist people call him?', '["Nova Prime","Star-Lord","Yondu","Quasar"]', 1, 'Peter Quill adopted the nickname Star-Lord from his childhood memories before leading the Guardians.'),
    ('Marvel', 'easy', 'Which emerald Infinity Stone did Doctor Strange safeguard inside the Eye of Agamotto?', '["Soul Stone","Mind Stone","Time Stone","Reality Stone"]', 2, 'The green Time Stone enabled Doctor Strange to trap Dormammu in a repeating time loop.'),
    ('Marvel', 'easy', 'Which airborne Avenger Sam Wilson uses high-tech mechanical wings and later inherits Captain America''s shield?', '["War Machine","Falcon","Starhawk","Darkhawk"]', 1, 'Sam Wilson debuted as Falcon in Captain America #117 (1969), Marvel''s first African American superhero.'),
    ('Marvel', 'easy', 'When was Marvel Comics founded?', '["1936","1939","1951","1932"]', 1, '1939 is the correct answer.'),
    ('Marvel', 'easy', 'This Marvel superhero is often called "The man without fear".', '["Daredevil","Wolverine","Thor","Hulk"]', 0, 'Daredevil is the correct answer.')
) AS v(topic, difficulty, question_text, options, correct_answer_index, explanation)
WHERE NOT EXISTS (
    SELECT 1 FROM public.questions q WHERE lower(q.question_text) = lower(v.question_text)
);

INSERT INTO public.questions (topic, difficulty, question_text, options, correct_answer_index, explanation)
SELECT v.topic, v.difficulty::public.difficulty_level, v.question_text, v.options::jsonb, v.correct_answer_index, v.explanation
FROM (VALUES
    ('Marvel', 'medium', 'Which nearly indestructible fictional metal alloy bonds permanently to Wolverine’s bones and claws?', '["Vibranium","Adamantium","Carbonadium","Promethium"]', 1, 'The clandestine Weapon X experiment coated Logan’s mutant bone claws in true Adamantium.'),
    ('Marvel', 'medium', 'Blind defense attorney Matt Murdock protects Hell’s Kitchen at night under which acrobatic vigilante identity?', '["Moon Knight","Iron Fist","Daredevil","Punisher"]', 2, 'Radioactive waste blinded Matt Murdock as a boy while amplifying his remaining senses into radar vision.'),
    ('Marvel', 'medium', 'Which Mad Titan seeks all six Infinity Stones to wipe out half of all life across the cosmos?', '["Kang the Conqueror","Thanos","Ultron","Galactus"]', 1, 'Created by Jim Starlin in 1973, Thanos famously snapped his fingers with the Infinity Gauntlet.'),
    ('Marvel', 'medium', 'Which fictional Eastern European nation is ruled by armored sorcerer-monarch Victor von Doom?', '["Sokovia","Genosha","Latveria","Madripoor"]', 2, 'Latveria’s capital Doomstadt sits beneath Doctor Doom’s mountain fortress.'),
    ('Marvel', 'medium', 'Which Master of the Mystic Arts serves as Earth’s Sorcerer Supreme from 177A Bleecker Street?', '["Doctor Strange","Scarlet Witch","Wong","Baron Mordo"]', 0, 'Former neurosurgeon Stephen Strange protects Earth from extradimensional threats inside the Sanctum Sanctorum.'),
    ('Marvel', 'medium', 'At which dying-star dwarven forge did Eitri craft Thor''s battleaxe Stormbreaker?', '["Knowhere","Nidavellir","Vormir","Xandar"]', 1, 'Nidavellir orbits a neutron star whose intense heat melted Uru metal for Asgardian weapons.'),
    ('Marvel', 'medium', 'Which billionaire industrialist Norman Osborn terrorizes New York atop a bat-shaped glider as a laughing Spider-Man foe?', '["Hobgoblin","Green Goblin","Vulture","Electro"]', 1, 'Norman Osborn''s Goblin formula grants superhuman strength alongside pumpkin bombs and razor bats.'),
    ('Marvel', 'medium', 'Which Cajun X-Men hero Remy LeBeau charges playing cards with explosive kinetic energy?', '["Nightcrawler","Gambit","Iceman","Pyro"]', 1, 'Created by Chris Claremont and Jim Lee in 1990, Gambit pairs charged cards with a collapsible bo staff.'),
    ('Marvel', 'medium', 'Who is the hulking, fiercely intelligent New York crime lord Wilson Fisk who clashes with Daredevil and Spider-Man?', '["Hammerhead","The Kingpin","Tombstone","Silvermane"]', 1, 'Behind a facade of solid muscle rather than fat, Wilson Fisk rules East Coast crime syndicates as The Kingpin.'),
    ('Marvel', 'medium', 'What is the name of the elite all-female Wakandan royal guard led by General Okoye?', '["Midnight Angels","Dora Milaje","Hatut Zeraze","Jabari Guard"]', 1, 'Wielding vibranium spears, the Dora Milaje serve as sworn protectors of the Wakandan throne.'),
    ('Marvel', 'medium', 'In Captain America: Civil War, which Sokovian tactician turns Tony Stark and Steve Rogers against one another without superpowers?', '["Baron Zemo","Arnim Zola","Baron Strucker","Crossbones"]', 0, 'Helmut Zemo uncovers Bucky Barnes''s 1991 footage to fracture the Avengers from within.'),
    ('Marvel', 'medium', 'Which synthetic Avenger with a Mind Stone forehead gem is born from Tony Stark''s AI J.A.R.V.I.S. and Ultron''s vibranium cradle?', '["Adam Warlock","Wonder Man","Vision","Machine Man"]', 2, 'Vision proves worthy to lift Mjolnir moments after awakening in Avengers: Age of Ultron.'),
    ('Marvel', 'medium', 'Under what heroic and mystical title does chaos-magic wielder Wanda Maximoff cast spells alongside the Avengers?', '["Enchantress","Scarlet Witch","Magik","Clea"]', 1, 'Created in 1964, Wanda Maximoff grew from Brotherhood recruit into one of Marvel''s strongest mystics.'),
    ('Marvel', 'medium', 'Which blue-furred, devil-tailed X-Men acrobat Kurt Wagner teleports with a sudden ''BAMF'' and puff of brimstone?', '["Beast","Archangel","Nightcrawler","Colossus"]', 2, 'Nightcrawler navigates through the Brimstone Dimension to instantly blink across short distances.'),
    ('Marvel', 'medium', 'Which intergalactic peacekeeping force defends the planet Xandar across Marvel''s cosmic stories?', '["Shi''ar Imperial Guard","Nova Corps","Kree Starforce","Ravagers"]', 1, 'Centurions of the Nova Corps draw energy from the Xandarian Worldmind.'),
    ('Marvel', 'medium', 'Which former Marine Frank Castle fights organized crime ruthlessly after losing his family in Central Park?', '["Moon Knight","Punisher","Ghost Rider","Blade"]', 1, 'The Punisher debuted as an antagonist in The Amazing Spider-Man #129 (1974).'),
    ('Marvel', 'medium', 'Which supernatural Marvel antihero bonds stunt motorcyclist Johnny Blaze with the fiery Spirit of Vengeance?', '["Daredevil","Ghost Rider","Damon Hellstrom","Moon Knight"]', 1, 'Ghost Rider unleashes the Penance Stare while riding a blazing Hell Cycle.'),
    ('Marvel', 'medium', 'Which half-vampire ''Daywalker'' Eric Brooks hunts creatures of the night using silver blades after debuting in 1973?', '["Morbius","Blade","Dracula","Werewolf by Night"]', 1, 'Created by Marv Wolfman and Gene Colan, Blade kicked off Marvel''s late-1990s film renaissance.'),
    ('Marvel', 'medium', 'Which severed colossal head of an ancient Celestial drifts in space as the lawless outpost and home of The Collector?', '["Ego","Sakaar","Knowhere","Vormir"]', 2, 'Dan Abnett and Andy Lanning introduced Knowhere as the Guardians of the Galaxy''s remote base.'),
    ('Marvel', 'medium', 'Who are the four original founding members of Marvel''s Fantastic Four?', '["Reed Richards, Sue Storm, Johnny Storm, Ben Grimm","Tony Stark, Steve Rogers, Thor, Bruce Banner","Scott Summers, Jean Grey, Hank McCoy, Warren Worthington","Peter Parker, Gwen Stacy, Harry Osborn, Eddie Brock"]', 0, 'Stan Lee and Jack Kirby launched the Marvel Age of Comics with Fantastic Four #1 in 1961.'),
    ('Marvel', 'medium', 'Which militaristic extraterrestrial empire ruled by the Supreme Intelligence wages a centuries-long war with the Skrulls?', '["Badoon","Kree Empire","Chitauri","Brood"]', 1, 'The blue- and pink-skinned Kree live on Hala and created the Inhumans and Captain Mar-Vell.'),
    ('Marvel', 'medium', 'From what mystical Asgardian ore was Thor''s hammer Mjolnir forged?', '["Adamantium","Vibranium","Uru","Promethium"]', 2, 'Dense, magic-absorbent Uru absorbs enchantments stronger than ordinary terrestrial metals.'),
    ('Marvel', 'medium', 'Which Brooklyn teenager steps up to wield electric Venom blasts and invisibility as a new Spider-Man?', '["Miguel O''Hara","Miles Morales","Ben Reilly","Kaine Parker"]', 1, 'Created by Brian Michael Bendis and Sara Pichelli in 2011, Miles Morales stars across Spider-Verse films and games.'),
    ('Marvel', 'medium', 'In The Avengers #1 (1963), which founding member actually coined the team name ''The Avengers''?', '["Captain America","Iron Man","Janet van Dyne (The Wasp)","Thor"]', 2, 'Janet van Dyne declared the team needed something dramatic and colorful, proposing ''The Avengers''.'),
    ('Marvel', 'medium', 'Which towering mutant-hunting robots were built by robotics pioneer Bolivar Trask to eradicate Homo superior?', '["Adaptoids","Ultron Drones","Sentinels","Doombots"]', 2, 'First appearing in X-Men #14 (1965), Sentinels evolved into world-ruling threats in Days of Future Past.'),
    ('Marvel', 'medium', 'What is the real full name of Captain America?', '["Steven Grant Rogers","Steven William Rogers","Steven John Rogers","Steven Peggy Rogers"]', 0, 'Steven Grant Rogers is the correct answer.'),
    ('Marvel', 'medium', 'In Marvel comics, which of the following is not one of the infinity stones?', '["Time","Power","Soul","Energy"]', 3, 'Energy is the correct answer.'),
    ('Marvel', 'medium', 'Who created Ultron of Earth-616?', '["Henry Pym","Reed Richards","Tony Stark","Amadeus Cho"]', 0, 'Henry Pym is the correct answer.'),
    ('Marvel', 'medium', 'What is the real name of the "Master Of Magnetism" Magneto?', '["Pietro Maximoff","Max Eisenhardt","Charles Xavier","Johann Schmidt"]', 1, 'Max Eisenhardt is the correct answer.'),
    ('Marvel', 'medium', 'In the Marvel comic "The Superior Spider-Man", Peter Parker''s body is taken over by which character?', '["Eddie Brock","Mary Jane","Norman Osborn","Otto Octavius"]', 3, 'Otto Octavius is the correct answer.')
) AS v(topic, difficulty, question_text, options, correct_answer_index, explanation)
WHERE NOT EXISTS (
    SELECT 1 FROM public.questions q WHERE lower(q.question_text) = lower(v.question_text)
);

INSERT INTO public.questions (topic, difficulty, question_text, options, correct_answer_index, explanation)
SELECT v.topic, v.difficulty::public.difficulty_level, v.question_text, v.options::jsonb, v.correct_answer_index, v.explanation
FROM (VALUES
    ('Marvel', 'hard', 'Which visionary artist known as "The King" co-created Captain America, Fantastic Four, X-Men, Avengers, and Black Panther?', '["Steve Ditko","Jack Kirby","John Romita Sr.","Jim Steranko"]', 1, 'Jack Kirby drew foundational eras for both Marvel and DC Comics across a five-decade career.'),
    ('Marvel', 'hard', 'In which 1962 Marvel anthology comic book did Spider-Man make his historic debut?', '["Tales of Suspense #39","Journey into Mystery #83","Amazing Fantasy #15","Tales to Astonish #27"]', 2, 'Written by Stan Lee and illustrated by Steve Ditko, Amazing Fantasy #15 became Marvel’s most coveted issue.'),
    ('Marvel', 'hard', 'Which Zenn-La astronomer sacrificed his freedom as herald to planet-devourer Galactus in exchange for sparing his world?', '["Nova","Silver Surfer","Adam Warlock","Beta Ray Bill"]', 1, 'Norrin Radd was imbued with the Power Cosmic and transformed into the Silver Surfer.'),
    ('Marvel', 'hard', 'In Chris Claremont and John Byrne’s iconic 1980 X-Men storyline, which hero transforms into the Dark Phoenix?', '["Jean Grey","Ororo Munroe","Kitty Pryde","Emma Frost"]', 0, 'The Dark Phoenix Saga remains one of Marvel’s defining cosmic tragedies.'),
    ('Marvel', 'hard', 'What alien planet acts as the living symbiote homeworld of Venom and Carnage in Marvel Comics?', '["Xandar","Hala","Sakaar","Klyntar"]', 3, 'Brian Michael Bendis introduced Klyntar in Guardians of the Galaxy Vol. 3 (2014).'),
    ('Marvel', 'hard', 'Which reclusive artist co-created both Spider-Man and Doctor Strange with Stan Lee in the early 1960s?', '["Jack Kirby","Steve Ditko","Don Heck","Gene Colan"]', 1, 'Steve Ditko''s expressive geometry defined Spider-Man''s agility and Doctor Strange''s psychedelic dimensions.'),
    ('Marvel', 'hard', 'Under what original 1939 publishing imprint did Martin Goodman launch Marvel Comics #1 with Namor and the original Human Torch?', '["Atlas Comics","Timely Comics","Fawcett Publications","Charlton Comics"]', 1, 'Goodman''s company published as Timely Comics in the 1940s and Atlas in the 1950s before becoming Marvel.'),
    ('Marvel', 'hard', 'What multiverse earth designation traditionally belongs to Marvel''s primary classic comic book continuity?', '["Earth-1610","Earth-616","Earth-199999","Earth-928"]', 1, 'Writer Alan Moore and Dave Thorpe helped establish ''Earth-616'' during early Captain Britain stories.'),
    ('Marvel', 'hard', 'In Jonathan Hickman''s Secret Wars (2015), what stitched-together patchwork planet of surviving realities does God Emperor Doom rule?', '["Counter-Earth","Battleworld","Krakoa","Limbo"]', 1, 'Each domain on Battleworld preserved remnants from collapsed parallel Marvel universes.'),
    ('Marvel', 'hard', 'Which sentient mutant island became a sovereign mutant nation during Jonathan Hickman''s 2019 House of X era?', '["Genosha","Utopia","Krakoa","Avalon"]', 2, 'First seen as a monstrous island in Giant-Size X-Men #1, Krakoa offered habitat and resurrection to all mutants.'),
    ('Marvel', 'hard', 'Which crimson Venom offspring first bonded with serial killer Cletus Kasady in The Amazing Spider-Man #361?', '["Toxin","Scream","Carnage","Anti-Venom"]', 2, 'Carnage proved far more chaotic than Venom, forcing Spider-Man and Eddie Brock into uneasy truces.'),
    ('Marvel', 'hard', 'Born five millennia ago in ancient Egypt under the name En Sabah Nur, which survival-obsessed X-Men tyrant commands Celestial tech?', '["Mister Sinister","Apocalypse","Kang","High Evolutionary"]', 1, 'Apocalypse recruits Four Horsemen whenever testing Earth''s mutants through chaos.'),
    ('Marvel', 'hard', 'Which flagship Marvel title defied the Comics Code Authority in 1971 by releasing issues #96–98 about drug abuse without its approval seal?', '["The Amazing Spider-Man","Daredevil","Fantastic Four","The Incredible Hulk"]', 0, 'After the U.S. government asked Stan Lee for an anti-drug story, public support pushed the Code to loosen its rules.'),
    ('Marvel', 'hard', 'Which Korbinite alien warrior proved worthy of lifting Mjolnir in Thor #337 and was gifted Stormbreaker by Odin?', '["Thunderstrike","Beta Ray Bill","Balder","Heimdall"]', 1, 'Walter Simonson created Beta Ray Bill, whose horse-like face hid noble warrior honor.'),
    ('Marvel', 'hard', 'Which troubled vigilante—sharing personas Marc Spector, Steven Grant, and Jake Lockley—serves Egyptian moon god Khonshu?', '["Iron Fist","Moon Knight","Sentry","Nighthawk"]', 1, 'Moon Knight first hunted Werewolf by Night in 1975 wearing silver-accented armor.'),
    ('Marvel', 'hard', 'Which golden-skinned, three-faced cosmic entity safeguards balance across the entire Marvel Multiverse?', '["Eternity","The Living Tribunal","The Watcher","Beyonder"]', 1, 'The Living Tribunal answers directly to the One-Above-All and judges threats to universal equilibrium.'),
    ('Marvel', 'hard', 'Who directed Marvel Studios'' inaugural self-financed MCU film Iron Man (2008)?', '["Joss Whedon","Jon Favreau","Joe Johnston","Kenneth Branagh"]', 1, 'Jon Favreau also portrayed Tony Stark''s loyal driver and security chief Happy Hogan.'),
    ('Marvel', 'hard', 'Which haunting 1987 Spider-Man story by J.M. DeMatteis and Mike Zeck ends with Sergei Kravinoff burying Peter Parker alive?', '["Sinister Six","Kraven''s Last Hunt","Clone Saga","Spider-Island"]', 1, 'Kraven temporarily dons Spider-Man''s black suit to prove himself superior to the spider he hunted.'),
    ('Marvel', 'hard', 'Which 31st-century time-traveling conqueror born Nathaniel Richards repeatedly clashes with the Avengers across epochs?', '["Annihilus","Kang the Conqueror","Baron Zemo","Graviton"]', 1, 'Nathaniel Richards has ruled timelines under aliases including Rama-Tut, Immortus, and Kang.'),
    ('Marvel', 'hard', 'When Mark Millar and Bryan Hitch revamped Nick Fury for The Ultimates (2002), which actor''s likeness did they model him after?', '["Laurence Fishburne","Samuel L. Jackson","Keith David","Wesley Snipes"]', 1, 'Samuel L. Jackson granted permission for his Ultimate likeness, leading directly to his MCU casting.'),
    ('Marvel', 'hard', 'Who is the acerbic blind martial-arts mentor of the Chaste who trained young Matt Murdock in Daredevil''s origin?', '["Master Izo","Stick","Lei Kung","Shang-Chi"]', 1, 'Frank Miller created Stick in Daredevil #176 to deepen Matt Murdock''s ninja rivalry with The Hand.'),
    ('Marvel', 'hard', 'In Marvel''s 2008 Secret Invasion crossover, which shapeshifting alien race secretly infiltrated Earth''s heroes and governments?', '["The Kree","The Skrulls","The Shi''ar","The Badoon"]', 1, 'Led by Queen Veranke, Skrull sleeper agents impersonated heroes like Spider-Woman for years.'),
    ('Marvel', 'hard', 'Created artificially by the Enclave in Fantastic Four #66–67, which golden cosmic hero later became custodian of the Soul Gem?', '["Nova","Adam Warlock","Captain Mar-Vell","Quasar"]', 1, 'Roy Thomas and Gil Kane reimagined ''Him'' into messianic cosmic hero Adam Warlock.'),
    ('Marvel', 'hard', 'Which sinister HYDRA biochemist transferred his mind into a robotic torso housing a glowing chest-screen face?', '["Doctor Faustus","Arnim Zola","Red Skull","Baron Strucker"]', 1, 'Jack Kirby designed Arnim Zola''s surreal TV-chest bio-body in Captain America #208 (1977).'),
    ('Marvel', 'hard', 'Who wrote the landmark 1986 noir thriller arc Daredevil: Born Again alongside illustrator David Mazzucchelli?', '["Frank Miller","Chris Claremont","Roger Stern","Ann Nocenti"]', 0, 'Born Again charts Kingpin dismantling Matt Murdock''s life after learning his secret identity.'),
    ('Marvel', 'hard', 'Which cosmic Watcher stationed in the Blue Area of Earth''s Moon routinely breaks his oath of non-interference?', '["Uatu","Ikaris","Eternity","Kronos"]', 0, 'Uatu narrates Marvel''s What If...? series whenever alternate branching timelines unfold.'),
    ('Marvel', 'hard', 'Which underwater Atlantean antihero angrily hurled a frozen block into the sea in The Avengers #4 (1964), thawing Captain America?', '["Attuma","Namor","Triton","Stingray"]', 1, 'Namor the Sub-Mariner unknowingly released Steve Rogers from suspended animation inside a block of ice.'),
    ('Marvel', 'hard', 'Better known by his nickname Logan, what is Wolverine''s birth name?', '["Thomas Wilde","Logan Wolf","James Howlett","John Savage"]', 2, 'James Howlett is the correct answer.'),
    ('Marvel', 'hard', 'In the Marvel Universe, the planet of Svartalfheim is home to what race?', '["Kronans","Dark Elves","Frost Giants","Skrulls"]', 1, 'Dark Elves is the correct answer.'),
    ('Marvel', 'hard', 'In Marvel Comics, Taurus is the founder and leader of which criminal organization?', '["Scorpio","Zodiac","Tiger Mafia","The Union"]', 1, 'Zodiac is the correct answer.')
) AS v(topic, difficulty, question_text, options, correct_answer_index, explanation)
WHERE NOT EXISTS (
    SELECT 1 FROM public.questions q WHERE lower(q.question_text) = lower(v.question_text)
);

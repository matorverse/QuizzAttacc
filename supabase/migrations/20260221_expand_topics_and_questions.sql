-- Expand QuizzAttacc topics from 5 to 13 and add 720 new difficulty-balanced questions
-- New topics: Movies, TV Shows, Video Games, Music, Anime & Manga, Mythology, Geography, Tech & Computing
-- Each new topic contains 90 questions (30 easy, 30 medium, 30 hard)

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
        'Mythology', 'Geography', 'Tech & Computing'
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
    ('Movies', 'easy', 'In Disney''s The Lion King (1994), what is the name of Simba''s scheming uncle?', '["Scar","Mufasa","Zazu","Rafiki"]', 0, 'Scar plots with the hyenas to seize Pride Rock from Mufasa and Simba.'),
    ('Movies', 'easy', 'Which Pixar film follows 78-year-old balloon salesman Carl Fredricksen lifting his house toward Paradise Falls?', '["Toy Story","Up","Coco","WALL-E"]', 1, 'Up (2009) opens with Carl tying thousands of helium balloons to his home.'),
    ('Movies', 'easy', 'Who directed both Jurassic Park and Schindler''s List in 1993?', '["James Cameron","Ridley Scott","Steven Spielberg","George Lucas"]', 2, 'Steven Spielberg directed both landmarks in the same calendar year.'),
    ('Movies', 'easy', 'In The Matrix (1999), which color pill does Neo swallow to learn the truth about the Matrix?', '["Blue pill","Green pill","Yellow pill","Red pill"]', 3, 'Morpheus offers the blue pill to remain asleep or the red pill to wake up.'),
    ('Movies', 'easy', 'What rare breed of dragon is Toothless in How to Train Your Dragon?', '["Night Fury","Gronckle","Deadly Nadder","Monstrous Nightmare"]', 0, 'Toothless is the elusive Night Fury befriended by Hiccup on Berk.'),
    ('Movies', 'easy', 'Who plays the character of Po in the Kung Fu Panda movies?', '["Jim Petersson","Jack Black","McConahey Ramses","Mirana Jonnes"]', 1, 'Jack Black is the correct answer.'),
    ('Movies', 'easy', 'Who in Pulp Fiction says "No, they got the metric system there, they wouldn''t know what the f*** a Quarter Pounder is."', '["Jimmie Dimmick","Vincent Vega","Jules Winnfield","Butch Coolidge"]', 1, 'Vincent Vega is the correct answer.'),
    ('Movies', 'easy', 'Which year was the first official Youtube Rewind released?', '["2012","2010","2013","2011"]', 1, '2010 is the correct answer.'),
    ('Movies', 'easy', 'Which of these actors/actresses is NOT a part of the cast for the 2016 movie "Suicide Squad"?', '["Jared Leto","Margot Robbie","Will Smith","Scarlett Johansson"]', 3, 'Scarlett Johansson is the correct answer.'),
    ('Movies', 'easy', 'In "Jurassic World", what is the name of the dinosaur that is a genetic hybrid?', '["Pteranodon","Indominus Rex","Mosasaurus","Tyrannosaurus Rex"]', 1, 'Indominus Rex is the correct answer.'),
    ('Movies', 'easy', 'What name did Tom Hanks give to his volleyball companion in the film `Cast Away`?', '["Jones","Friday","Wilson","Billy"]', 2, 'Wilson is the correct answer.'),
    ('Movies', 'easy', 'In "ALF", what was ALF''s real name?', '["Gordon Shumway","Gordon Foster","Gordon von Gam","Gordon Milipp"]', 0, 'Gordon Shumway is the correct answer.'),
    ('Movies', 'easy', 'In the movie "Spaceballs", what are the Spaceballs attempting to steal from Planet Druidia?', '["Air","Princess Lonestar","The Schwartz","Meatballs"]', 0, 'Air is the correct answer.'),
    ('Movies', 'easy', 'In Avengers: Infinity War, where was the Soul Stone located?', '["Vormir","Asgard","Xandar","Knowhere"]', 0, 'Vormir is the correct answer.'),
    ('Movies', 'easy', 'Which of the following is not the name of a "Bond Girl"?', '["Pam Bouvier","Vanessa Kensington","Mary Goodnight","Wai Lin"]', 1, 'Vanessa Kensington is the correct answer.'),
    ('Movies', 'easy', 'Who directed the Kill Bill movies?', '["David Lean","Arnold Schwarzenegger","Quentin Tarantino","Stanley Kubrick"]', 2, 'Quentin Tarantino is the correct answer.'),
    ('Movies', 'easy', 'This movie contains the quote, "Houston, we have a problem."', '["Marooned","Capricorn One","The Right Stuff","Apollo 13"]', 3, 'Apollo 13 is the correct answer.'),
    ('Movies', 'easy', 'Who plays Jack Burton in the movie "Big Trouble in Little China?"', '["Kurt Russell","Patrick Swayze","Harrison Ford","John Cusack"]', 0, 'Kurt Russell is the correct answer.'),
    ('Movies', 'easy', 'Which of the following actors has only been in a Quentin Tarantino directed film once?', '["John Travolta","Harvey Keitel","Samuel L. Jackson","Christoph Waltz"]', 0, 'John Travolta is the correct answer.'),
    ('Movies', 'easy', 'Who directed the 2017 movie "The Shape of Water"?', '["Steven Spielberg","Guillermo del Toro","Martin Scorsese","James Cameron"]', 1, 'Guillermo del Toro is the correct answer.'),
    ('Movies', 'easy', 'What is the orange and white bot''s name in "Star Wars: The Force Awakens"?', '["R2-D2","BB-3","AA-A","BB-8"]', 3, 'BB-8 is the correct answer.'),
    ('Movies', 'easy', 'The 2016 Disney animated film ''Moana'' is based on which culture?', '["Native American","Japanese","Polynesian","Nordic"]', 2, 'Polynesian is the correct answer.'),
    ('Movies', 'easy', 'Who directed the movies "Pulp Fiction", "Reservoir Dogs" and "Django Unchained"?', '["James Cameron","Quentin Tarantino","Martin Scorcese","Steven Spielberg"]', 1, 'Quentin Tarantino is the correct answer.'),
    ('Movies', 'easy', 'What is the name of the fictional retro-mod band starring Austin Powers as the lead vocalist?', '["Cough Fi","Spear Mint","Ming Tea","Mister E"]', 2, 'Ming Tea is the correct answer.'),
    ('Movies', 'easy', 'Which of the following was not one of "The Magnificent Seven"?', '["Steve McQueen","Charles Bronson","Robert Vaughn","Clint Eastwood"]', 3, 'Clint Eastwood is the correct answer.'),
    ('Movies', 'easy', 'Which animated movie was first to feature a celebrity as a voice actor?', '["Toy Story","Aladdin","The Hunchback of Notre Dame","James and the Giant Peach"]', 1, 'Aladdin is the correct answer.'),
    ('Movies', 'easy', 'In the movie "V for Vendetta," what is the date that masked vigilante "V" urges people to remember?', '["September 5th","November 6th","November 4th","November 5th"]', 3, 'November 5th is the correct answer.'),
    ('Movies', 'easy', 'Who portrayed Han Solo in the Star Wars main film series?', '["Alec Guinness","Mark Hamill","Peter Cushing","Harrison Ford"]', 3, 'Harrison Ford is the correct answer.'),
    ('Movies', 'easy', 'Who plays protagonist Ethan Hunt in the "Mission: Impossible" film-series?', '["Pierce Brosnan","Tom Cruise","Sean Connery","Johnny Depp"]', 1, 'Tom Cruise is the correct answer.'),
    ('Movies', 'easy', 'What is the oldest Disney film?', '["Dumbo","Pinocchio","Snow White and the Seven Dwarfs","Fantasia"]', 2, 'Snow White and the Seven Dwarfs is the correct answer.')
) AS v(topic, difficulty, question_text, options, correct_answer_index, explanation)
WHERE NOT EXISTS (
    SELECT 1 FROM public.questions q WHERE lower(q.question_text) = lower(v.question_text)
);

INSERT INTO public.questions (topic, difficulty, question_text, options, correct_answer_index, explanation)
SELECT v.topic, v.difficulty::public.difficulty_level, v.question_text, v.options::jsonb, v.correct_answer_index, v.explanation
FROM (VALUES
    ('Movies', 'medium', 'Which 2019 South Korean thriller directed by Bong Joon-ho became the first non-English language film to win Best Picture at the Oscars?', '["Oldboy","Minari","Parasite","Train to Busan"]', 2, 'Parasite won four Academy Awards, including Best Picture and Best Director.'),
    ('Movies', 'medium', 'What is the fictional African nation rich in vibranium featured in Marvel''s Black Panther (2018)?', '["Sokovia","Genosha","Zamunda","Wakanda"]', 3, 'Wakanda hides its advanced vibranium-powered society from the outside world.'),
    ('Movies', 'medium', 'In Inception (2010), what object does Dom Cobb spin as his personal totem to check if he is dreaming?', '["A silver coin","A pewter spinning top","A pocket watch","A loaded die"]', 1, 'Cobb''s spinning top belonged to Mal and keeps spinning indefinitely inside a dream.'),
    ('Movies', 'medium', 'Which actor voiced the fast-talking Genie in Disney''s animated classic Aladdin (1992)?', '["Robin Williams","Eddie Murphy","Jim Carrey","Billy Crystal"]', 0, 'Robin Williams improvised dozens of celebrity impressions during recording sessions.'),
    ('Movies', 'medium', 'What snowbound resort hotel serves as the setting for Stanley Kubrick''s The Shining (1980)?', '["The Bates Motel","The Continental Hotel","The Overlook Hotel","The Grand Budapest Hotel"]', 2, 'Jack Torrance takes the winter caretaker job at the isolated Overlook Hotel.'),
    ('Movies', 'medium', 'Which actor auditioned for the role of Luke Skywalker?', '["Kurt Russell","James Remar","Laurence Fishburne","Christopher Lambert"]', 0, 'Kurt Russell is the correct answer.'),
    ('Movies', 'medium', 'What mutated animals act as monsters in the movie ''Night of the Lepus''?', '["Rabbits","Dogs","Rats","Bats"]', 0, 'Rabbits is the correct answer.'),
    ('Movies', 'medium', 'Johnny Depp made his big-screen acting debut in which film?', '["Halloween","A Nightmare on Elm Street","My Bloody Valentine","Friday the 13th"]', 1, 'A Nightmare on Elm Street is the correct answer.'),
    ('Movies', 'medium', 'In the Friday The 13th series, what is Jason''s mother''s first name?', '["Christine","Mary","Pamela","Angeline"]', 2, 'Pamela is the correct answer.'),
    ('Movies', 'medium', 'In what year was the first Transformers movie released?', '["2007","1984","2009","1986"]', 3, '1986 is the correct answer.'),
    ('Movies', 'medium', 'Which star actor was in "Top Gun", "Jerry Maguire" and "Born on the Fourth of July"?', '["John Travolta","Kelly McGillis","George Clooney","Tom Cruise"]', 3, 'Tom Cruise is the correct answer.'),
    ('Movies', 'medium', 'What city did the monster attack in the film, "Cloverfield"?', '["Las Vegas, Nevada","Orlando, Florida","New York, New York","Chicago, Illinois"]', 2, 'New York, New York is the correct answer.'),
    ('Movies', 'medium', 'Who played the Cenobite called "Pinhead" in the original Hellraiser films?', '["Doug Savant","Doug Jones","Doug Benson","Doug Bradley"]', 3, 'Doug Bradley is the correct answer.'),
    ('Movies', 'medium', 'Which of the following James Bond villains is not affiliated with the SPECTRE organization?', '["Rosa Klebb","Dr. Julius No","Auric Goldfinger","Emilio Largo"]', 2, 'Auric Goldfinger is the correct answer.'),
    ('Movies', 'medium', 'What year did the movie "Napoleon Dynamite" come out?', '["2005","2003","2002","2004"]', 3, '2004 is the correct answer.'),
    ('Movies', 'medium', 'In which African country was the 2006 film ''Blood Diamond'' mostly set in?', '["Liberia","Central African Republic","Sierra Leone","Burkina Faso"]', 2, 'Sierra Leone is the correct answer.'),
    ('Movies', 'medium', 'Who provided a majority of the songs and lyrics for "Spirit: Stallion of the Cimarron"?', '["Oasis","Smash Mouth","Air Supply","Bryan Adams"]', 3, 'Bryan Adams is the correct answer.'),
    ('Movies', 'medium', 'Which of these Disney classics was released in 1970?', '["The Fox and the Hound","The Little Mermaid","The Aristocats","One Hundred and One Dalmatians"]', 2, 'The Aristocats is the correct answer.'),
    ('Movies', 'medium', 'Which Marvel superhero did Chris Evans play prior to his role as Captain America?', '["Cyclops","Iceman","Daredevil","Human Torch"]', 3, 'Human Torch is the correct answer.'),
    ('Movies', 'medium', 'Which former Star Trek actor directed Three Men and a Baby (1987)?', '["William Shatner","George Takei","James Doohan","Leonard Nimoy"]', 3, 'Leonard Nimoy is the correct answer.'),
    ('Movies', 'medium', 'Which one of these actors is said to be cut from the film ''E.T. the Extra-Terrestrial''?', '["Andy Kaufman","Harrison Ford","Arnold Schwarzenegger","Michael J. Fox"]', 1, 'Harrison Ford is the correct answer.'),
    ('Movies', 'medium', 'What film did James Cameron''s Avatar dethrone as the highest-grossing film ever?', '["Gone with the Wind","Titanic","Jaws","Star Wars"]', 1, 'Titanic is the correct answer.'),
    ('Movies', 'medium', 'Which DC superhero was NOT included in the 2017 movie "Justice League"?', '["Wonder Woman","Cyborg","Batman","Green Arrow"]', 3, 'Green Arrow is the correct answer.'),
    ('Movies', 'medium', 'What is the name of the character Nicolas Cage plays in the movie "National Treasure?"', '["George Washington Swanson","Thomas Jefferson Walker","Benjamin Franklin Gates","John Quincy Beckett"]', 2, 'Benjamin Franklin Gates is the correct answer.'),
    ('Movies', 'medium', 'Which stand-up comedian voiced the talking parrot "Iago" in Disney''s 1992 adaptation of Aladdin?', '["Jonathan Freeman","Gilbert Gottfried","Pauly Shore","Robin Williams"]', 1, 'Gilbert Gottfried is the correct answer.'),
    ('Movies', 'medium', 'In the movie “The Iron Giant,” this character is the protagonist.', '["Annie Hughes","Kent Mansley","Dean McCoppin","Hogarth Hughes"]', 3, 'Hogarth Hughes is the correct answer.'),
    ('Movies', 'medium', 'This movie contains the quote, "What we''ve got here is a failure to communicate."', '["The Graduate","Bonnie and Clyde","In the Heat of the Night","Cool Hand Luke"]', 3, 'Cool Hand Luke is the correct answer.'),
    ('Movies', 'medium', 'The 1939 movie "The Wizard of Oz" contained a horse that changed color, what material did they use to achieve this effect?', '["Gelatin","Paint","CGI Effect","Dye"]', 0, 'Gelatin is the correct answer.'),
    ('Movies', 'medium', 'In the film "John Wick" why does John Wick get out of retirement?', '["He was punched in the face","He needed money","He got mugged","His puppy is killed and his car was stolen"]', 3, 'His puppy is killed and his car was stolen is the correct answer.'),
    ('Movies', 'medium', 'About how much money did it cost for Tommy Wiseau to make his masterpiece "The Room" (2003)?', '["$6 Million","$20,000","$1 Million","$10 Million"]', 0, '$6 Million is the correct answer.')
) AS v(topic, difficulty, question_text, options, correct_answer_index, explanation)
WHERE NOT EXISTS (
    SELECT 1 FROM public.questions q WHERE lower(q.question_text) = lower(v.question_text)
);

INSERT INTO public.questions (topic, difficulty, question_text, options, correct_answer_index, explanation)
SELECT v.topic, v.difficulty::public.difficulty_level, v.question_text, v.options::jsonb, v.correct_answer_index, v.explanation
FROM (VALUES
    ('Movies', 'hard', 'Which film composer built the thunderous score for Interstellar (2014) around a cathedral pipe organ?', '["John Williams","Howard Shore","Hans Zimmer","Ennio Morricone"]', 2, 'Hans Zimmer recorded the Harrison & Harrison pipe organ at Temple Church in London.'),
    ('Movies', 'hard', 'Who composed the haunting orchestral score for Alfred Hitchcock''s Vertigo (1958)?', '["Max Steiner","Nino Rota","Bernard Herrmann","Elmer Bernstein"]', 2, 'Bernard Herrmann also scored Psycho, North by Northwest, and Taxi Driver.'),
    ('Movies', 'hard', 'Who portrayed the cunning terrorist leader Hans Gruber in Die Hard (1988)?', '["Alan Rickman","Jeremy Irons","Gary Oldman","Christopher Lee"]', 0, 'Die Hard marked Alan Rickman in his breakout feature film role.'),
    ('Movies', 'hard', 'In Ridley Scott''s Blade Runner (1982), what is the surname of the bio-robotics magnate who runs the corporation making replicants?', '["Weyland","Tyrell","Wallace","Seldon"]', 1, 'Dr. Eldon Tyrell founded the Tyrell Corporation in Los Angeles, 2019.'),
    ('Movies', 'hard', 'Which 1962 David Lean epic captured sweeping Wadi Rum desert vistas on 65mm Super Panavision 70 film?', '["Ben-Hur","Doctor Zhivago","The Bridge on the River Kwai","Lawrence of Arabia"]', 3, 'Lawrence of Arabia won seven Oscars, including Best Cinematography and Best Picture.'),
    ('Movies', 'hard', 'Which Soviet director crafted the philosophical sci-fi landmarks Solaris (1972) and Stalker (1979)?', '["Sergei Eisenstein","Andrei Tarkovsky","Dziga Vertov","Elem Klimov"]', 1, 'Andrei Tarkovsky became renowned for slow cinema, poetic imagery, and spiritual sci-fi.'),
    ('Movies', 'hard', 'Throughout The Godfather film series, which fruit repeatedly appears shortly before scenes of betrayal or death?', '["Lemons","Oranges","Grapefruits","Limes"]', 1, 'Production designer Dean Tavoularis used bright oranges as a recurring visual omen.'),
    ('Movies', 'hard', 'Which 1927 German Expressionist silent epic directed by Fritz Lang imagined a towering city split between elite planners and underground laborers?', '["Nosferatu","The Cabinet of Dr. Caligari","Metropolis","M"]', 2, 'Metropolis set the visual blueprint for futuristic cityscapes in cinema.'),
    ('Movies', 'hard', 'Who invented the Steadicam camera stabilizer, using it first on Bound for Glory and later for the hallway scenes of The Shining?', '["Garrett Brown","Haskell Wexler","Roger Deakins","Conrad Hall"]', 0, 'Garrett Brown won an Academy Award for Technical Achievement for creating the Steadicam.'),
    ('Movies', 'hard', 'Which actor filmed several weeks as Marty McFly in Back to the Future (1985) before Michael J. Fox took over the lead?', '["C. Thomas Howell","John Cusack","Eric Stoltz","Anthony Michael Hall"]', 2, 'Director Robert Zemeckis felt the role needed Michael J. Fox''s lighter comedic timing.'),
    ('Movies', 'hard', 'Which 1950 Akira Kurosawa classic presents four contradictory eyewitness testimonies of an attack in a bamboo forest?', '["Ikiru","Rashomon","Yojimbo","Ran"]', 1, 'Rashomon inspired the storytelling phrase known as the Rashomon effect.'),
    ('Movies', 'hard', 'Which 1975 thriller launched the modern summer blockbuster era even though its mechanical shark, Bruce, frequently malfunctioned on set?', '["Alien","The French Connection","Jaws","Close Encounters of the Third Kind"]', 2, 'Hiding the malfunctioning shark built stronger suspense around John Williams''s two-note motif.'),
    ('Movies', 'hard', 'Which cinematographer won three consecutive Oscars for Best Cinematography on Gravity, Birdman, and The Revenant?', '["Roger Deakins","Janusz Kaminski","Hoyte van Hoytema","Emmanuel Lubezki"]', 3, 'Emmanuel Lubezki is also known for his long unbroken shots in Children of Men.'),
    ('Movies', 'hard', 'In 2001: A Space Odyssey, what 1892 song does HAL 9000 slowly sing while Dave Bowman shuts down his higher memory banks?', '["The Blue Danube","Daisy Bell (Bicycle Built for Two)","Moonlight Sonata","Ave Maria"]', 1, 'Arthur C. Clarke chose Daisy Bell after hearing an early Bell Labs IBM 704 vocal synthesis demo.'),
    ('Movies', 'hard', 'For which 1954 Japanese monster classic did composer Akira Ifukube draw a resin-coated leather glove along double-bass strings to craft the creature''s roar?', '["King Kong","Godzilla","Mothra","Gamera"]', 1, 'Slowed-down playback created the unmistakable metallic shriek of Gojira (Godzilla).'),
    ('Movies', 'hard', 'Which constructed alien language did linguist Marc Okrand expand with full grammar and vocabulary for Star Trek III: The Search for Spock?', '["Huttese","Sindarin","Klingon","Na''vi"]', 2, 'Marc Okrand built Klingon from early guttural sounds devised by actor James Doohan.'),
    ('Movies', 'hard', 'Which renowned cinematographer photographed No Country for Old Men, Skyfall, and won Academy Awards for Blade Runner 2049 and 1917?', '["Roger Deakins","Robert Richardson","Wally Pfister","Darius Khondji"]', 0, 'Sir Roger Deakins finally won his first Oscar on his fourteenth nomination with Blade Runner 2049.'),
    ('Movies', 'hard', 'Who wrote the Academy Award-winning original screenplay for Roman Polanski''s 1974 neo-noir Chinatown?', '["Paul Schrader","Robert Towne","William Goldman","Paddy Chayefsky"]', 1, 'Robert Towne''s Chinatown script is widely taught as a benchmark in tightly structured screenwriting.'),
    ('Movies', 'hard', 'Which 1982 Disney sci-fi film blended backlit hand-painted animation with over fifteen minutes of groundbreaking 3D CGI sequences?', '["The Black Hole","Tron","WarGames","The Last Starfighter"]', 1, 'Tron starred Jeff Bridges as software programmer Kevin Flynn inside the ENCOM mainframe.'),
    ('Movies', 'hard', 'Which French New Wave pioneer directed the 1960 landmark film Breathless starring Jean-Paul Belmondo and Jean Seberg?', '["Francois Truffaut","Agnes Varda","Jean-Luc Godard","Eric Rohmer"]', 2, 'Jean-Luc Godard popularized energetic jump cuts and handheld street cinematography in Breathless.'),
    ('Movies', 'hard', 'In order to cut costs, what were most of the extras of Mad Max (1979) paid with?', '["They weren''t paid","Fast food","Beer","Food stamps"]', 2, 'Beer is the correct answer.'),
    ('Movies', 'hard', 'Which 1994 film did Roger Ebert famously despise, saying "I hated hated hated hated hated this movie".', '["Richie Rich","The Santa Clause","3 Ninjas Kick Back","North"]', 3, 'North is the correct answer.'),
    ('Movies', 'hard', 'What was the first movie to ever use a Wilhelm Scream?', '["Treasure of the Sierra Madre","Distant Drums","The Charge at Feather River","Indiana Jones"]', 1, 'Distant Drums is the correct answer.'),
    ('Movies', 'hard', 'In the film "Harry Potter and the Order of The Phoenix", why was Harry Potter''s scream, after Sirius Black died, muted?', '["Too Violent","Too Loud","Too Harsh","Too Agonizing"]', 3, 'Too Agonizing is the correct answer.'),
    ('Movies', 'hard', 'What is the species of the "Predator" in the 1987 movie "Predator"?', '["Xenomorph","Praetorian","Yautja","Phocrex"]', 2, 'Yautja is the correct answer.'),
    ('Movies', 'hard', 'What did Alfred Hitchcock use as blood in the film "Psycho"?', '["Red food coloring","Ketchup","Chocolate syrup","Maple syrup"]', 2, 'Chocolate syrup is the correct answer.'),
    ('Movies', 'hard', 'Which actress portrayed Dr. Grace Augustine in the James Cameron movie "Avatar"?', '["Jessica Chastain","Alyssa Monroe","Melissa Beckett","Sigourney Weaver"]', 3, 'Sigourney Weaver is the correct answer.'),
    ('Movies', 'hard', 'Which actors made up the trio in "The Good, the Bad, and the Ugly"?', '["Clint Eastwood, Eli Wallach, and Lee Van Cleef","Sergio Leone, Ennio Morricone, and Tonino Delli Colli","Aldo Giuffrè, Mario Brega, and Luigi Pistilli","Yul Brynner, Steve McQueen, and Charles Bronson"]', 0, 'Clint Eastwood, Eli Wallach, and Lee Van Cleef is the correct answer.'),
    ('Movies', 'hard', 'Which of the following films was directed by Ivan Reitman, written by Gary Ross, featured Kevin Kline, and was released in 1993?', '["Dave","John","Will","Carl"]', 0, 'Dave is the correct answer.'),
    ('Movies', 'hard', 'In the film "Interstellar", how long did they spend on Miller''s planet?', '["26 years, 4 months, and 10 days","23 years, 4 months, and 8 days","15 years, 2 months, and 15 days","10 months and 6 days"]', 1, '23 years, 4 months, and 8 days is the correct answer.')
) AS v(topic, difficulty, question_text, options, correct_answer_index, explanation)
WHERE NOT EXISTS (
    SELECT 1 FROM public.questions q WHERE lower(q.question_text) = lower(v.question_text)
);

INSERT INTO public.questions (topic, difficulty, question_text, options, correct_answer_index, explanation)
SELECT v.topic, v.difficulty::public.difficulty_level, v.question_text, v.options::jsonb, v.correct_answer_index, v.explanation
FROM (VALUES
    ('TV Shows', 'easy', 'What is the name of the Manhattan coffeehouse where the main cast gathers in Friends?', '["Monk''s Cafe","Luke''s Diner","Central Perk","MacLaren''s Pub"]', 2, 'The orange couch inside Central Perk was the signature hangout of Friends.'),
    ('TV Shows', 'easy', 'In Breaking Bad, what high school subject does Walter White teach before his criminal descent?', '["Physics","Chemistry","Biology","Mathematics"]', 1, 'Walter White applies his chemistry background from J.P. Wynne High School.'),
    ('TV Shows', 'easy', 'Which animated series follows 12-year-old Air Nomad monk Aang learning to master all four elements?', '["Dragon Ball Z","Samurai Jack","Avatar: The Last Airbender","Teen Titans"]', 2, 'Avatar: The Last Airbender spans Water, Earth, and Fire books across three seasons.'),
    ('TV Shows', 'easy', 'In Stranger Things, what is the name of the small Indiana town where Will Byers vanishes?', '["Hawkins","Riverdale","Sunnydale","Stars Hollow"]', 0, 'Hawkins National Laboratory sits near the portal to the Upside Down.'),
    ('TV Shows', 'easy', 'On The Office (US), which regional paper company employs Michael Scott and Jim Halpert?', '["Wernham Hogg","Dunder Mifflin","Sabre Electronics","Vance Refrigeration"]', 1, 'Michael Scott manages the Scranton, Pennsylvania branch of Dunder Mifflin.'),
    ('TV Shows', 'easy', 'What TV show featured older women named Blanche, Rose, Dorothy and Sophia?', '["The Wonder Years","Family Ties","The Golden Girls","Cheers"]', 2, 'The Golden Girls is the correct answer.'),
    ('TV Shows', 'easy', 'In the cartoon ''SpongeBob SquarePants'', what did the acronym E.V.I.L stand for?', '["Every Villain Is Lemonade","Every Villain Is Lemons","Each Villain Is Lemonade","Every Villain Is Limes"]', 1, 'Every Villain Is Lemons is the correct answer.'),
    ('TV Shows', 'easy', 'What was the name of the the first episode of Doctor Who to air in 1963?', '["The Daleks","An Unearthly Child","The Aztecs","The Edge of Destruction"]', 1, 'An Unearthly Child is the correct answer.'),
    ('TV Shows', 'easy', 'What is the name of Chris''s brother in "Everybody Hates Chris"?', '["Jerome","Greg","Drew","Joe"]', 2, 'Drew is the correct answer.'),
    ('TV Shows', 'easy', 'In the show "Tengen Toppa Gurren Lagann" what is the name of the character who force everyone to live underground?', '["King Loname","Kingloname","Lord Genome","Lordgenome"]', 3, 'Lordgenome is the correct answer.'),
    ('TV Shows', 'easy', 'What was the name of the police officer in the cartoon "Top Cat"?', '["Murphy","Barbrady","Dibble","Mahoney"]', 2, 'Dibble is the correct answer.'),
    ('TV Shows', 'easy', 'The HBO series "Game of Thrones" is based on which series of books?', '["The Notebook","The Wheel of Time","A Song of Ice and Fire","Harry Potter"]', 2, 'A Song of Ice and Fire is the correct answer.'),
    ('TV Shows', 'easy', 'Which of these Disney shows is classified as an anime?', '["The Emperor''s New School","Hannah Montana","Cory in the House","Stitch!"]', 3, 'Stitch! is the correct answer.'),
    ('TV Shows', 'easy', 'In the TV show "Mad Men", what was Donald Draper''s birthname?', '["Donald Draper","John Ashbury","Richard \"Dick\" Whitman","Michael \"Mikey\" Wilhelm"]', 2, 'Richard "Dick" Whitman is the correct answer.'),
    ('TV Shows', 'easy', 'In Supernatural, what''s is Sam''s brothers name?', '["Mike","Dean","Steve","Dave"]', 1, 'Dean is the correct answer.'),
    ('TV Shows', 'easy', 'In "Star Trek: Voyager", which episode did Voyager establish real-time communication with Starfleet Headquarters?', '["Message In A Bottle","Counterpoint","Pathfinder","Someone To Watch Over Me"]', 2, 'Pathfinder is the correct answer.'),
    ('TV Shows', 'easy', 'The "Psycho" series of videos on YouTube was created by which of the following?', '["Dan Bell","Billy Familia","RiDGiD STUDiOS","VeganGainz"]', 2, 'RiDGiD STUDiOS is the correct answer.'),
    ('TV Shows', 'easy', 'In the show "Futurama" what is Fry''s full name?', '["Fry Philip","Fry Rodríguez","Philip J. Fry","Fry J. Philip"]', 2, 'Philip J. Fry is the correct answer.'),
    ('TV Shows', 'easy', 'In the original Star Trek TV series, what was Captain James T. Kirk''s middle name?', '["Tyrone","Trevor","Tiberius","Travis"]', 2, 'Tiberius is the correct answer.'),
    ('TV Shows', 'easy', 'Which of these Bojack Horseman characters is a human?', '["Lennie Turtletaub","Princess Carolyn","Todd Chavez","Tom Jumbo-Grumbo"]', 2, 'Todd Chavez is the correct answer.'),
    ('TV Shows', 'easy', 'What is the name of the planet that the Doctor from television series "Doctor Who" comes from?', '["Gallifrey","Skaro","Sontar","Mondas"]', 0, 'Gallifrey is the correct answer.'),
    ('TV Shows', 'easy', 'Who is the star of the AMC series Breaking Bad?', '["Jesse Pinkman","Skyler White","Saul Goodman","Walter White"]', 3, 'Walter White is the correct answer.'),
    ('TV Shows', 'easy', 'Who won the 10th season of Big Brother in the United States?', '["Hayden Moss","Dick Donato","Adam Jasinski","Dan Gheesling"]', 3, 'Dan Gheesling is the correct answer.'),
    ('TV Shows', 'easy', 'In the Star Trek universe, what color is Vulcan blood?', '["Blue","Purple","Green","Red"]', 2, 'Green is the correct answer.'),
    ('TV Shows', 'easy', 'Which of the following won the first season of American Idol in 2002?', '["Chris Daughtry","Justin Guarini","Ruben Studdard","Kelly Clarkson"]', 3, 'Kelly Clarkson is the correct answer.'),
    ('TV Shows', 'easy', 'What NBC sitcom once saw two of its characters try to pitch NBC on a sitcom about nothing?', '["Becker","Seinfeld","Frasier","Friends"]', 1, 'Seinfeld is the correct answer.'),
    ('TV Shows', 'easy', 'In season one of the Netflix political drama "House of Cards", what government position does Frank Underwood hold?', '["Attorney General","President","Chief of Staff","House Majority Whip"]', 3, 'House Majority Whip is the correct answer.'),
    ('TV Shows', 'easy', 'In the TV show "Cheers", Sam Malone was a former relief pitcher for which baseball team?', '["Milwaukee Brewers","Boston Red Sox","New York Mets","Baltimore Orioles"]', 1, 'Boston Red Sox is the correct answer.'),
    ('TV Shows', 'easy', 'In "Rick And Morty", who shot "Mr. Poopybutthole" in the episode "Total Rickall"?', '["Beth","Morty","Rick","Jerry"]', 0, 'Beth is the correct answer.'),
    ('TV Shows', 'easy', 'In the show "Dragonball Z", what is the name of Cell''s most powerful attack?', '["Super Kamehameha","Cell Kamehameha","Solar Kamehameha","Android Kamehameha"]', 2, 'Solar Kamehameha is the correct answer.')
) AS v(topic, difficulty, question_text, options, correct_answer_index, explanation)
WHERE NOT EXISTS (
    SELECT 1 FROM public.questions q WHERE lower(q.question_text) = lower(v.question_text)
);

INSERT INTO public.questions (topic, difficulty, question_text, options, correct_answer_index, explanation)
SELECT v.topic, v.difficulty::public.difficulty_level, v.question_text, v.options::jsonb, v.correct_answer_index, v.explanation
FROM (VALUES
    ('TV Shows', 'medium', 'What words serve as the ancestral motto of House Stark in HBO drama Game of Thrones?', '["Fire and Blood","Hear Me Roar","Ours Is the Fury","Winter Is Coming"]', 3, '"Winter Is Coming" is the warning motto of the Starks of Winterfell.'),
    ('TV Shows', 'medium', 'In Star Wars series The Mandalorian, what is the true given name of the child nicknamed "Baby Yoda"?', '["Grogu","Ahsoka","Plo Koon","Yaddle"]', 0, 'Ahsoka Tano telepathically learns his name is Grogu in Season 2.'),
    ('TV Shows', 'medium', 'Which comedy series takes place inside New York City precinct 99 under Captain Raymond Holt?', '["Parks and Recreation","Brooklyn Nine-Nine","Community","30 Rock"]', 1, 'Brooklyn Nine-Nine stars Andy Samberg as Detective Jake Peralta.'),
    ('TV Shows', 'medium', 'In Better Call Saul, what is flashy defense attorney Saul Goodman''s real birth name?', '["Howard Hamlin","Chuck McGill","Jimmy McGill","Gene Takavic"]', 2, 'James Morgan "Jimmy" McGill legally begins doing business as Saul Goodman.'),
    ('TV Shows', 'medium', 'Which workplace thriller centers on Lumon Industries employees who surgically split work memories from home life?', '["Westworld","Dark","Devs","Severance"]', 3, 'Severance separates "innie" office consciousness from "outie" personal memories.'),
    ('TV Shows', 'medium', 'Dee from "It''s Always Sunny in Philadelphia" has dated all of the following guys EXCEPT', '["Matthew \"Rickety Cricket\" Mara","Kevin Gallagher aka Lil'' Kevin","Colin the Thief","Ben the Soldier"]', 0, 'Matthew "Rickety Cricket" Mara is the correct answer.'),
    ('TV Shows', 'medium', 'The fictional movie ''Rochelle, Rochelle'' features in which sitcom?', '["Friends","Cheers","Seinfeld","Frasier"]', 2, 'Seinfeld is the correct answer.'),
    ('TV Shows', 'medium', 'Which WWF wrestler had the nickname "The Ayatollah of Rock ''N'' Rolla"?', '["Chris Jericho","Scott Hall","Shawn Michaels","Marty Jannetty"]', 0, 'Chris Jericho is the correct answer.'),
    ('TV Shows', 'medium', 'What breed of dog is "Scooby Doo"?', '["Doberman Pinscher","Great Dane","Boxer","Pit bull"]', 1, 'Great Dane is the correct answer.'),
    ('TV Shows', 'medium', 'The 1985 Toyota Corolla "AE86" was the hero car for what anime?', '["Ex Driver","Ghost MF","Initial D","Wangan Midnight"]', 2, 'Initial D is the correct answer.'),
    ('TV Shows', 'medium', 'In the show "The Office" who does Michael Scott eventually end up with?', '["Holly Flax","Pam Beesly","Jan Levinson","Angela Martin"]', 0, 'Holly Flax is the correct answer.'),
    ('TV Shows', 'medium', 'Who composed the theme song for The Simpsons?', '["John Williams","Ennio Morricone","Danny Elfman","Hans Zimmer"]', 2, 'Danny Elfman is the correct answer.'),
    ('TV Shows', 'medium', 'Out of the 3 Tots in Tots TV, who speaks French in the UK Version and Spanish in the US Version?', '["Tilly","Tiny","Tom","None of the Above"]', 0, 'Tilly is the correct answer.'),
    ('TV Shows', 'medium', 'Who was the original voice actor of Shaggy Rogers in Scooby-Doo?', '["Casey Kasem","Dante Basco","Frank Welker","Billy West"]', 0, 'Casey Kasem is the correct answer.'),
    ('TV Shows', 'medium', 'What is the setting of the show "Parks and Recreation"?', '["London, England","Pasadena, California","Eagleton, Indiana","Pawnee, Indiana"]', 3, 'Pawnee, Indiana is the correct answer.'),
    ('TV Shows', 'medium', 'The first half-hour CGI cartoon, ReBoot, aired on which year?', '["1994","1999","1998","1993"]', 0, '1994 is the correct answer.'),
    ('TV Shows', 'medium', 'Which of the following figures did NOT have a cameo on "The Drew Carey Show" (1995-2004)?', '["\"Weird Al\" Yankovic","Bill Cosby","Daffy Duck","Donald Trump"]', 1, 'Bill Cosby is the correct answer.'),
    ('TV Shows', 'medium', 'In "Breaking Bad," which main character was planned to be killed in Season 1 but wasn''t because the show creator liked the actor?', '["Saul Goodman","Hank Schrader","Gus Fring","Jesse Pinkman"]', 3, 'Jesse Pinkman is the correct answer.'),
    ('TV Shows', 'medium', 'What is the title of The Allman Brothers Band instrumental used as the theme to the BBC motoring show, ''Top Gear''?', '["Jessica","Sandra","Angela","Erica"]', 0, 'Jessica is the correct answer.'),
    ('TV Shows', 'medium', '"The A Team" first aired in the USA and in the UK in what year?', '["1985","1987","1983","1981"]', 2, '1983 is the correct answer.'),
    ('TV Shows', 'medium', 'In "Spongebob Squarepants," what is Mr. Krabs'' full name?', '["Eugene D. Krabs","Eugene J. Krabs","Eugene H. Krabs","Eugene G. Krabs"]', 2, 'Eugene H. Krabs is the correct answer.'),
    ('TV Shows', 'medium', 'In the episode of SpongeBob SquarePants, "Survival of the Idiots", Spongebob called Patrick which nickname?', '["Starfish","Dirty Dan","Larry","Pinhead"]', 3, 'Pinhead is the correct answer.'),
    ('TV Shows', 'medium', 'Which of the following was not an actor/actress on the American television show "Saturday Night Live" in Season 42?', '["Kate McKinnon","Mikey Day","Tina Fey","Sasheer Zamata"]', 2, 'Tina Fey is the correct answer.'),
    ('TV Shows', 'medium', 'In Game of Thrones what is the name of Jon Snow''s sword?', '["Longclaw","Widow''s Wail","Oathkeeper","Needle"]', 0, 'Longclaw is the correct answer.'),
    ('TV Shows', 'medium', 'Alan Reed is known for providing the voice of which character?', '["Bugs Bunny","Fred Flintstone","Fangface","G.I. Joe"]', 1, 'Fred Flintstone is the correct answer.'),
    ('TV Shows', 'medium', 'Which British writer wrote for both Doctor Who and Sherlock?', '["Russell T Davies","Toby Whithouse","Phil Ford","Steven Moffatt"]', 3, 'Steven Moffatt is the correct answer.'),
    ('TV Shows', 'medium', 'When did Spongebob Squarepants first air?', '["July 20, 2000","May 1, 1999","February 6, 2003","June 27, 1997"]', 1, 'May 1, 1999 is the correct answer.'),
    ('TV Shows', 'medium', 'What was Nickelodeon''s original name?', '["KidsTV","Pinwheel","Splat!","MTVKids"]', 1, 'Pinwheel is the correct answer.'),
    ('TV Shows', 'medium', 'Which of these television shows makes everyone look under their chair?', '["Saturday Night Live","Jimmy Fallon","Oprah","Larry Rubert"]', 2, 'Oprah is the correct answer.'),
    ('TV Shows', 'medium', 'What actor portrays Hogan "Wash" Washburne in the TV Show Firefly?', '["Adam Baldwin","Sean Maher","Nathan Fillion","Alan Tudyk"]', 3, 'Alan Tudyk is the correct answer.')
) AS v(topic, difficulty, question_text, options, correct_answer_index, explanation)
WHERE NOT EXISTS (
    SELECT 1 FROM public.questions q WHERE lower(q.question_text) = lower(v.question_text)
);

INSERT INTO public.questions (topic, difficulty, question_text, options, correct_answer_index, explanation)
SELECT v.topic, v.difficulty::public.difficulty_level, v.question_text, v.options::jsonb, v.correct_answer_index, v.explanation
FROM (VALUES
    ('TV Shows', 'hard', 'In David Lynch''s Twin Peaks, what diner pairing does FBI Agent Dale Cooper famously rave about?', '["Blueberry muffins and herbal tea","Cherry pie and black coffee","Pancakes and orange juice","Apple tart and espresso"]', 1, 'Agent Cooper praises the Double R Diner cherry pie and "damn fine coffee."'),
    ('TV Shows', 'hard', 'Which HBO crime drama devotes each of its five seasons to a different Baltimore institution—including docks, city hall, schools, and press?', '["The Sopranos","Oz","The Wire","Boardwalk Empire"]', 2, 'Created by David Simon, The Wire dissected Baltimore system by system.'),
    ('TV Shows', 'hard', 'In sci-fi drama The Expanse, what name does James Holden give the salvaged Martian corvette gunship?', '["Rocinante","Serenity","Pillar of Autumn","Nostromo"]', 0, 'Named after Don Quixote’s horse, the Rocinante becomes the crew’s flagship.'),
    ('TV Shows', 'hard', 'On Buffy the Vampire Slayer, what is the full name of Buffy’s British Watcher and school librarian?', '["Wesley Wyndam-Pryce","Merrick Jamison","Quentin Travers","Rupert Giles"]', 3, 'Rupert Giles mentors the Scooby Gang from the Sunnydale High library.'),
    ('TV Shows', 'hard', 'Which German Netflix mystery opens in Winden with a missing child linked to 33-year time-travel cycles?', '["1899","Dark","Babylon Berlin","Sense8"]', 1, 'Dark spans interconnected families across 1953, 1986, 2019, and beyond.'),
    ('TV Shows', 'hard', 'Who composed the dreamy bass-led theme song and haunting jazz score for Twin Peaks?', '["Howard Shore","Angelo Badalamenti","Thomas Newman","Cliff Martinez"]', 1, 'Angelo Badalamenti collaborated closely with David Lynch at the keyboard to evoke Laura Palmer''s theme.'),
    ('TV Shows', 'hard', 'In Lost, what exact six-number sequence haunts Hurley and must be keyed into the Dharma Initiative''s Swan station computer?', '["4, 8, 15, 16, 23, 42","3, 7, 14, 21, 28, 35","4, 9, 15, 19, 27, 42","5, 10, 15, 20, 25, 30"]', 0, 'The Valenzetti Equation numbers 4, 8, 15, 16, 23, and 42 appear everywhere on the island.'),
    ('TV Shows', 'hard', 'Which 1990s sci-fi drama created by J. Michael Straczynski was plotted ahead as a five-year novelistic arc aboard a neutral diplomatic space station?', '["Farscape","Stargate SG-1","Babylon 5","Space: Above and Beyond"]', 2, 'Babylon 5 pioneered long-form serialized television storytelling years before streaming.'),
    ('TV Shows', 'hard', 'In The Sopranos pilot, which visiting animals settle in Tony Soprano''s backyard swimming pool and trigger his anxiety when they leave?', '["A family of ducks","A stray black bear","A flock of geese","A pair of herons"]', 0, 'Tony subconsciously connects the departing wild ducks with fear of losing his own family.'),
    ('TV Shows', 'hard', 'Which British surreal sketch troupe launched Flying Circus on the BBC in 1969 featuring John Cleese, Michael Palin, and Terry Gilliam?', '["The Goodies","Monty Python","Blackadder","A Bit of Fry & Laurie"]', 1, 'Monty Python''s Flying Circus popularized sketches like Dead Parrot and the Ministry of Silly Walks.'),
    ('TV Shows', 'hard', 'In HBO''s Succession, what is the name of the global media conglomerate built by patriarch Logan Roy?', '["Pierce Global Media","Vaulter Corp","Waystar Royco","GoJo Holdings"]', 2, 'Logan Roy''s heirs fiercely maneuver across four seasons for control of Waystar Royco.'),
    ('TV Shows', 'hard', 'In Seinfeld, what fictional architect and latex-importer persona does George Costanza frequently invent?', '["Art Vandelay","Kel Varnsen","H.E. Pennypacker","Bob Sacamano"]', 0, 'Art Vandelay of Vandelay Industries serves as George''s recurring fake employment cover.'),
    ('TV Shows', 'hard', 'In Mr. Robot, what is the name of the masked hacktivist collective led by Mr. Robot and Elliot Alderson?', '["DedSec","fsociety","Dark Army","Allsafe"]', 1, 'Operating from an abandoned Coney Island arcade, fsociety targets conglomerate E Corp.'),
    ('TV Shows', 'hard', 'Which 1995 Irish-British sitcom starring Dermot Morgan followed three eccentric priests living on remote Craggy Island?', '["Peep Show","The IT Crowd","Father Ted","Spaced"]', 2, 'Created by Graham Linehan and Arthur Mathews, Father Ted remains a cult classic.'),
    ('TV Shows', 'hard', 'Which real-life Old West gunslinger is fatally shot mid-poker holding aces and eights in Season 1 of HBO''s Deadwood?', '["Al Swearengen","Seth Bullock","Wild Bill Hickok","Calamity Jane"]', 2, 'Keith Carradine played Wild Bill Hickok during his final days in the 1876 Dakota camp.'),
    ('TV Shows', 'hard', 'In True Detective Season 1, what mythical figure and eerie city name from Robert W. Chambers''s fiction haunt the Louisiana investigation?', '["Thoth and Memphis","The Yellow King and Carcosa","Azathoth and Arkham","Hastur and Camelot"]', 1, 'Detectives Rust Cohle and Marty Hart trace cult imagery back to Carcosa and the Yellow King.'),
    ('TV Shows', 'hard', 'Which acclaimed Danish political drama stars Sidse Babett Knudsen as Birgitte Nyborg, unexpectedly becoming prime minister?', '["The Killing","The Bridge","Borgen","Occupied"]', 2, 'Borgen derives its title from the nickname of Christiansborg Palace, seat of Danish parliament.'),
    ('TV Shows', 'hard', 'On sitcom Community, what rival institution led by plotting Dean Spreck repeatedly tries to sabotage Greendale Community College?', '["Pawnee College","City College","Hudson College","Borchert Academy"]', 1, 'City College funds paintball infiltrators and space-simulator rivalries against Greendale.'),
    ('TV Shows', 'hard', 'In the 2004 Battlestar Galactica series, which ruthless Rear Admiral commands the surviving sister ship Battlestar Pegasus?', '["Saul Tigh","Laura Roslin","Helena Cain","Karl Agathon"]', 2, 'Portrayed by Michelle Forbes, Admiral Helena Cain clashed sharply with Commander Adama.'),
    ('TV Shows', 'hard', 'In Mad Men Season 1, which nostalgic Kodak slide projector campaign inspires Don Draper''s ''not a spaceship, a time machine'' pitch?', '["The Kodak Carousel","The Kodak Instamatic","The Kodak Ektagraphic","The Kodak Flash"]', 0, 'Draper turns the Carousel''s circular wheel into an emotional reflection on family memory.'),
    ('TV Shows', 'hard', 'Which animated adult spy comedy voiced by H. Jon Benjamin runs at an intelligence agency before later leaping into themed coma seasons?', '["The Venture Bros.","Archer","Frisky Dingo","Sealab 2021"]', 1, 'Created by Adam Reed, Archer later reinvented seasons as Noir, Danger Island, and 1999.'),
    ('TV Shows', 'hard', 'At the BBC Radiophonic Workshop in 1963, who handcrafted the pioneering tape-loop electronic arrangement of the original Doctor Who theme?', '["Delia Derbyshire","Wendy Carlos","Laurie Spiegel","Daphne Oram"]', 0, 'Delia Derbyshire spliced oscillator and plucked-string magnetic tapes over composer Ron Grainer''s score.'),
    ('TV Shows', 'hard', 'Which co-produced HBO and BBC historical drama followed legionnaires Lucius Vorenus and Titus Pullo through the fall of the Roman Republic?', '["Spartacus","I, Claudius","Rome","Domina"]', 2, 'Shot largely at Cinecitta studios in Italy, Rome starred Kevin McKidd and Ray Stevenson.'),
    ('TV Shows', 'hard', 'In HBO comedy Silicon Valley, what benchmark metric invented for the show measures Richard Hendricks''s lossless compression engine?', '["Shannon Index","Weissman Score","Pied Ratio","Turing Factor"]', 1, 'Computer scientists Tsachy Weissman and Vinith Misra helped coin the Weissman Score for the series.'),
    ('TV Shows', 'hard', 'Which 2014 HBO drama co-created by Damon Lindelof explores grief three years after the unexplained ''Sudden Departure'' of 2% of humanity?', '["The OA","Station Eleven","The Leftovers","FlashForward"]', 2, 'Based on Tom Perrotta''s novel, The Leftovers starred Justin Theroux and Carrie Coon.'),
    ('TV Shows', 'hard', 'In Fargo Season 1, who portrays the chilling, riddle-spouting hitman Lorne Malvo who upends Lester Nygaard''s life?', '["Michael Stuhlbarg","David Thewlis","Billy Bob Thornton","Martin Freeman"]', 2, 'Billy Bob Thornton won a Golden Globe for his unsettling turn as Lorne Malvo.'),
    ('TV Shows', 'hard', 'In the classic anti-war comedy-drama M*A*S*H, which numbered mobile surgical unit served in Uijeongbu during the Korean War?', '["4077th M*A*S*H","3055th M*A*S*H","8063rd M*A*S*H","102nd M*A*S*H"]', 0, 'Hawkeye Pierce, Trapper John, and Radar O''Reilly served at the 4077th M*A*S*H.'),
    ('TV Shows', 'hard', 'Which BBC Sherlock Season 2 premiere updates Arthur Conan Doyle''s Irene Adler story with dominatrix ''The Woman''?', '["The Reichenbach Fall","A Scandal in Belgravia","The Great Game","His Last Vow"]', 1, 'Written by Steven Moffat, A Scandal in Belgravia starred Lara Pulver as Irene Adler.'),
    ('TV Shows', 'hard', 'Who portrayed real-life Soviet inorganic chemist Valery Legasov in HBO''s 2019 historical miniseries Chernobyl?', '["Stellan Skarsgard","Jared Harris","Paul Ritter","Ralph Ineson"]', 1, 'Jared Harris earned an Emmy nomination playing Legasov opposite Stellan Skarsgard.'),
    ('TV Shows', 'hard', 'Which FX espionage drama follows undercover KGB Directorate S officers Elizabeth and Philip Jennings posing as suburban travel agents?', '["Homeland","The Americans","Counterpart","Slow Horses"]', 1, 'The Americans ran for six acclaimed seasons starring Keri Russell and Matthew Rhys.')
) AS v(topic, difficulty, question_text, options, correct_answer_index, explanation)
WHERE NOT EXISTS (
    SELECT 1 FROM public.questions q WHERE lower(q.question_text) = lower(v.question_text)
);

INSERT INTO public.questions (topic, difficulty, question_text, options, correct_answer_index, explanation)
SELECT v.topic, v.difficulty::public.difficulty_level, v.question_text, v.options::jsonb, v.correct_answer_index, v.explanation
FROM (VALUES
    ('Video Games', 'easy', 'Which red-capped plumber is Nintendo''s flagship mascot in the Mushroom Kingdom?', '["Luigi","Wario","Mario","Toad"]', 2, 'Mario debuted as Jumpman in Donkey Kong (1981) before headlining Super Mario Bros.'),
    ('Video Games', 'easy', 'In Minecraft, which silent green creature sneaks up behind players before hissing and detonating?', '["Enderman","Creeper","Skeleton","Ghast"]', 1, 'The Creeper originated accidentally from a coding glitch on a pig model.'),
    ('Video Games', 'easy', 'Which long-running adventure series follows hero Link across the kingdom of Hyrule?', '["The Legend of Zelda","Fire Emblem","Xenoblade Chronicles","Metroid"]', 0, 'Link regularly wields the Master Sword in The Legend of Zelda series.'),
    ('Video Games', 'easy', 'In social deduction hit Among Us, what are the hidden saboteurs aboard the spaceship called?', '["Traitors","Phantoms","Rogues","Impostors"]', 3, 'Crewmates complete tasks and call emergency meetings to eject the Impostors.'),
    ('Video Games', 'easy', 'Which Epic Games battle royale shooter lets players harvest wood, brick, and metal to build mid-fight structures?', '["Apex Legends","Fortnite","PUBG","Warzone"]', 1, 'Fortnite Battle Royale turned rapid building edits into its signature mechanic.'),
    ('Video Games', 'easy', 'What was the Maximum Level in World of Warcraft: Battle for Azeroth?', '["150","90","100","120"]', 3, '120 is the correct answer.'),
    ('Video Games', 'easy', 'In the first game of the Sly Cooper franchise, what family heirloom did Sly Cooper want to steal back?', '["The Art of Sneak","Raccoonus Teachus","Thievius Raccoonus","Raccoon Training 101"]', 2, 'Thievius Raccoonus is the correct answer.'),
    ('Video Games', 'easy', 'Which of these is NOT a team available in the game Pokémon Go?', '["Team Instinct","Team Valor","Team Mystic","Team Rocket"]', 3, 'Team Rocket is the correct answer.'),
    ('Video Games', 'easy', 'Which of these characters is the mascot of the video game company SEGA?', '["Sonic the Hedgehog","Dynamite Headdy","Opa-Opa","Alex Kidd"]', 0, 'Sonic the Hedgehog is the correct answer.'),
    ('Video Games', 'easy', 'Which of these is NOT a playable character in "Left 4 Dead"?', '["Bill","Zoey","Louis","Nick"]', 3, 'Nick is the correct answer.'),
    ('Video Games', 'easy', 'The football video game series "Pro Evolution Soccer" is developed by which company?', '["Konami","THQ","Square Enix","Electronic Arts"]', 0, 'Konami is the correct answer.'),
    ('Video Games', 'easy', 'Which Pokémon can learn the move "Secret Power" by leveling up?', '["Audino","Type:Null","Silvally","Arceus"]', 0, 'Audino is the correct answer.'),
    ('Video Games', 'easy', 'Who is the main protagonist of Dead Space?', '["Isaac Clarke","Master Chief","Commander Shepard","Gordon Freeman"]', 0, 'Isaac Clarke is the correct answer.'),
    ('Video Games', 'easy', 'Who is the main protagonist in the ''Ratchet and Clank'' game series?', '["Captin Qwark","Clank","Ratchet","Dr Nefarious"]', 2, 'Ratchet is the correct answer.'),
    ('Video Games', 'easy', 'In the game "Overwatch," what are the names of the two Australian criminals from the Junkers faction?', '["Ana and Pharah","Junkrat and Roadhog","McCree and Deadeye","Roadrat and Junkhog"]', 1, 'Junkrat and Roadhog is the correct answer.'),
    ('Video Games', 'easy', 'The name of the Metroid series comes from what?', '["The main character''s name","The final boss''s name","An enemy in the game","A spaceship''s name"]', 2, 'An enemy in the game is the correct answer.'),
    ('Video Games', 'easy', 'What year was the game Team Fortress 2 released?', '["2005","2009","2007","2010"]', 2, '2007 is the correct answer.'),
    ('Video Games', 'easy', 'What is the first weapon you acquire in Half-Life?', '["Your fists","The H.E.V suit","A pistol","A crowbar"]', 3, 'A crowbar is the correct answer.'),
    ('Video Games', 'easy', 'What is the hardest possible difficulty in "Deus Ex: Mankind Divided"?', '["I Never Asked For This","Guru","Nightmare","Extreme"]', 0, 'I Never Asked For This is the correct answer.'),
    ('Video Games', 'easy', 'In Need for Speed: Most Wanted (2005), what was the name of the main antagonist?', '["Hector \"Ming\" Domingo","Toru \"Bull\" Sato","Clarence \"Razor\" Callahan","Karl \"Baron\" Smit"]', 2, 'Clarence "Razor" Callahan is the correct answer.'),
    ('Video Games', 'easy', 'Who in this list is one of the co-founders of Valve?', '["Robin Walker","Marc Laidlaw","Gabe Newell","Ray Ueno"]', 2, 'Gabe Newell is the correct answer.'),
    ('Video Games', 'easy', 'What is the code name of Morgana the cat in Persona 5?', '["Mona","Zorro","Panther","Nightstalker"]', 0, 'Mona is the correct answer.'),
    ('Video Games', 'easy', 'Which of the following games has the largest map size?', '["Just Cause 2","Grand Theft Auto 5","The Witcher 3: Wild Hunt","The Elder Scrolls 4: Oblivion"]', 0, 'Just Cause 2 is the correct answer.'),
    ('Video Games', 'easy', 'In most FPS video games such as Counter-Strike, shooting which part of the body does the highest damage?', '["Chest","Head","Leg","Arm"]', 1, 'Head is the correct answer.'),
    ('Video Games', 'easy', 'In Spyro the Dragon, what is Spyro''s dragonfly friend called?', '["Sparx","Spinkles","Sparky","Sam"]', 0, 'Sparx is the correct answer.'),
    ('Video Games', 'easy', 'In "Call Of Duty: Zombies", what is the name of the Pack-A-Punched Crossbow?', '["Predator","Longinus","Awful Lawton","V-R11"]', 2, 'Awful Lawton is the correct answer.'),
    ('Video Games', 'easy', 'In Kingdom Hearts, how many members does Organization XIII have in total?', '["14","12","13","10"]', 0, '14 is the correct answer.'),
    ('Video Games', 'easy', 'Which of the following names is the "Mega Man" Franchise known as in Japan?', '["Mega Man","Scissorsman","Paperman","Rockman"]', 3, 'Rockman is the correct answer.'),
    ('Video Games', 'easy', 'In the game "Fire Emblem: Shadow Dragon", what is the central protagonist''s name?', '["Marth","Robin","Roy","Eliwood"]', 0, 'Marth is the correct answer.'),
    ('Video Games', 'easy', 'Who made Garry''s Mod?', '["Facepunch Studios","Randy Newman","Gabe Newell","Garry Newman"]', 3, 'Garry Newman is the correct answer.')
) AS v(topic, difficulty, question_text, options, correct_answer_index, explanation)
WHERE NOT EXISTS (
    SELECT 1 FROM public.questions q WHERE lower(q.question_text) = lower(v.question_text)
);

INSERT INTO public.questions (topic, difficulty, question_text, options, correct_answer_index, explanation)
SELECT v.topic, v.difficulty::public.difficulty_level, v.question_text, v.options::jsonb, v.correct_answer_index, v.explanation
FROM (VALUES
    ('Video Games', 'medium', 'Which sarcastic AI tests—and taunts—Chell inside Aperture Science throughout the Portal series?', '["SHODAN","Cortana","GLaDOS","EDI"]', 2, 'GLaDOS (Genetic Lifeform and Disk Operating System) is voiced by Ellen McLain.'),
    ('Video Games', 'medium', 'What sprawling sun-drenched city serves as the main playground of Grand Theft Auto V?', '["Liberty City","Vice City","San Fierro","Los Santos"]', 3, 'Los Santos and neighboring Blaine County form the southern San Andreas map.'),
    ('Video Games', 'medium', 'Which 2020 roguelike starring Zagreus attempting to escape the Underworld was developed by Supergiant Games?', '["Hades","Dead Cells","Hollow Knight","Enter the Gungeon"]', 0, 'Hades won Game of the Year at multiple awards for its combat and reactive storytelling.'),
    ('Video Games', 'medium', 'In The Witcher 3: Wild Hunt, what name does Geralt of Rivia give to every horse he rides?', '["Epona","Roach","Agro","Torrent"]', 1, 'Geralt traditionally names every mare he rides Roach.'),
    ('Video Games', 'medium', 'Which 5v5 tactical shooter by Riot Games features Agents competing around planting and defusing the Spike?', '["Overwatch","Valorant","Counter-Strike","Rainbow Six Siege"]', 1, 'Valorant combines precise tactical gunplay with Agent utility abilities.'),
    ('Video Games', 'medium', 'In Overwatch, what is Lúcio''s full name?', '["Lúcio Correia Dos Santos","Lúcio João Lucas","Lúcio Chupar Prima","Lúcio Luiz Lós Guilherme"]', 0, 'Lúcio Correia Dos Santos is the correct answer.'),
    ('Video Games', 'medium', 'In Sid Meier''s Civilization V, which World Wonder can only be built in cities on or next to a desert?', '["The Pyramids","Petra","Alhambra","Mausoleum of Maussollos"]', 1, 'Petra is the correct answer.'),
    ('Video Games', 'medium', 'In "Halo 2", what is the name of the monitor of Installation 05?', '["031 Exuberant Witness","343 Guilty Spark","252 Biodis Expolsion","2401 Penitent Tangent"]', 3, '2401 Penitent Tangent is the correct answer.'),
    ('Video Games', 'medium', 'Which of these characters does not appear in "Nier: Automata"?', '["A2","2B","A1","9S"]', 2, 'A1 is the correct answer.'),
    ('Video Games', 'medium', 'Which of these is NOT a faction included in the game Counter-Strike: Global Offensive?', '["GSG-9","Elite Crew","Phoenix Connexion","BOPE"]', 3, 'BOPE is the correct answer.'),
    ('Video Games', 'medium', 'How many games are there in the "Colony Wars" series for the PlayStation?', '["3","4","2","5"]', 0, '3 is the correct answer.'),
    ('Video Games', 'medium', 'In "Kingdom Hearts", who abducts Jasmine in the Lamp Chamber?', '["Captain Hook","Riku Replica","Xaldin","Riku"]', 3, 'Riku is the correct answer.'),
    ('Video Games', 'medium', 'How many Wii consoles were sold worldwide?', '["101,630,000","67,000,000","148,000,000","80,000,000"]', 0, '101,630,000 is the correct answer.'),
    ('Video Games', 'medium', 'In Left 4 Dead, what is the name of the virus, as designated by CEDA, that causes most humans to turn into the Infected?', '["T-Virus","Green Flu","Yellow Fever","Raspberry Sniffles"]', 1, 'Green Flu is the correct answer.'),
    ('Video Games', 'medium', 'Sean Bean voices the character of "Martin Septim" in which Elder Scrolls game?', '["The Elder Scrolls Online","The Elder Scrolls V: Skyrim","The Elder Scrolls IV: Oblivion","The Elder Scrolls III: Morrowind"]', 2, 'The Elder Scrolls IV: Oblivion is the correct answer.'),
    ('Video Games', 'medium', 'What country is Sean Matsuda from in Street Fighter?', '["Japan","Brazil","UK","USA"]', 1, 'Brazil is the correct answer.'),
    ('Video Games', 'medium', 'Who voices Max Payne in the 2001 game "Max Payne"?', '["Hideo Kojima","James McCaffrey","Troy Baker","Sam Lake"]', 1, 'James McCaffrey is the correct answer.'),
    ('Video Games', 'medium', 'In Star Wars: Republic Commando (2005), what is the name of the squad that you play as?', '["Echo Squad","Alpha Squad","Delta Squad","Omega Squad"]', 2, 'Delta Squad is the correct answer.'),
    ('Video Games', 'medium', 'Which of these is not a DLC vehicle in "Mario Kart 8"?', '["Bone Rattler","Wild Wiggler","300 SL Roadster","B Dasher"]', 1, 'Wild Wiggler is the correct answer.'),
    ('Video Games', 'medium', 'In which U.S. state is Far Cry 5''s fictional setting ''Hope County'' located?', '["Idaho","Wyoming","North Carolina","Montana"]', 3, 'Montana is the correct answer.'),
    ('Video Games', 'medium', 'In the 1980s, a service called Gameline allowed users to download games to what console?', '["ColecoVision","Atari 2600","Sega Genesis","Nintendo Entertainment System"]', 1, 'Atari 2600 is the correct answer.'),
    ('Video Games', 'medium', 'Which country is featured in Ace Combat 5: The Unsung War?', '["Osea","Japan","Australia","Aurelia"]', 0, 'Osea is the correct answer.'),
    ('Video Games', 'medium', 'Which Sonic the Hedgehog game introudced Knuckles the Echidna?', '["Sonic Adventure","Sonic the Hedgehog 2","Sonic & Knuckles","Sonic the Hedgehog 3"]', 3, 'Sonic the Hedgehog 3 is the correct answer.'),
    ('Video Games', 'medium', 'How many stars are there to collect in Super Mario 64?', '["80","120","100","60"]', 1, '120 is the correct answer.'),
    ('Video Games', 'medium', 'Which of the following colors does the Zombie eyes glow in the "Nuketown" map in "Call of Duty: Black Ops II" Zombies mode?', '["Red and Blue","Yellow and Red","Blue and White","Yellow and Blue"]', 3, 'Yellow and Blue is the correct answer.'),
    ('Video Games', 'medium', 'How many Star Spirits do you rescue in the Nintendo 64 video game "Paper Mario"?', '["5","12","10","7"]', 3, '7 is the correct answer.'),
    ('Video Games', 'medium', 'Danganronpa Another Episode: Ultra Despair Girls is set after which Danganronpa game?', '["Danganronpa 2: Goodbye Despair","Danganronpa 3: The End of Hope''s Peak High School","Danganronpa V3: Killing Harmony","Danganronpa: Trigger Happy Havoc"]', 3, 'Danganronpa: Trigger Happy Havoc is the correct answer.'),
    ('Video Games', 'medium', 'In the video game "Pizza Tower", what is the protagonist''s name?', '["Peppino","Spinachio","Pastachio","Pepper"]', 0, 'Peppino is the correct answer.'),
    ('Video Games', 'medium', 'In "Call Of Duty: Zombies", completing which map''s main easter egg will reward you with the achievement, "High Maintenance"?', '["Ascension","Mob Of The Dead","Origins","Die Rise"]', 3, 'Die Rise is the correct answer.'),
    ('Video Games', 'medium', 'In Portal, what color is the Morality Core?', '["Yellow","Purple","Blue","Red"]', 1, 'Purple is the correct answer.')
) AS v(topic, difficulty, question_text, options, correct_answer_index, explanation)
WHERE NOT EXISTS (
    SELECT 1 FROM public.questions q WHERE lower(q.question_text) = lower(v.question_text)
);

INSERT INTO public.questions (topic, difficulty, question_text, options, correct_answer_index, explanation)
SELECT v.topic, v.difficulty::public.difficulty_level, v.question_text, v.options::jsonb, v.correct_answer_index, v.explanation
FROM (VALUES
    ('Video Games', 'hard', 'Which 2011 FromSoftware RPG popularized the interconnected "Bonfire" checkpoint loop across the land of Lordran?', '["Demon''s Souls","Bloodborne","Dark Souls","Sekiro"]', 2, 'Dark Souls introduced bonfires, estus flasks, and Lordran’s interconnected world.'),
    ('Video Games', 'hard', 'In The Elder Scrolls III: Morrowind (2002), what volcanic island forms the main playable setting?', '["Vvardenfell","Solstheim","Tamriel","Cyrodiil"]', 0, 'Vvardenfell surrounds Red Mountain and houses Morrowind’s Great Houses.'),
    ('Video Games', 'hard', 'What was Nintendo’s internal development codename for the GameCube prior to release?', '["Project Reality","Project Cafe","Revolution","Project Dolphin"]', 3, 'Project Dolphin inspired the DOL prefix found on official GameCube hardware codes.'),
    ('Video Games', 'hard', 'In Metal Gear Solid (1998), which FOXHOUND psychic boss could read your PlayStation memory card until you switched controller ports?', '["Psycho Mantis","Sniper Wolf","Vulcan Raven","Revolver Ocelot"]', 0, 'Plugging the controller into Port 2 prevented Psycho Mantis from reading player inputs.'),
    ('Video Games', 'hard', 'What is the name of the ruined subterranean bug kingdom explored in Team Cherry''s Hollow Knight?', '["Pharloom","Deepnest","Hallownest","Greenpath"]', 2, 'Hollow Knight takes place across the fallen insect realm of Hallownest.'),
    ('Video Games', 'hard', 'Which game in the "Monster Hunter" series introduced the "Insect Glaive" weapon?', '["Monster Hunter Freedom","Monster Hunter Stories","Monster Hunter 2","Monster Hunter 4"]', 3, 'Monster Hunter 4 is the correct answer.'),
    ('Video Games', 'hard', 'In the Fallout series, on which date did The Great War happen?', '["May 15th, 2058","December 14th, 2069","October 23rd, 2077","November 5th, 2076"]', 2, 'October 23rd, 2077 is the correct answer.'),
    ('Video Games', 'hard', 'What was the first game to utilize Valve''s "Source 2" engine?', '["Counter-Strike: Global Offensive","Artifact","Dota 2","Pirates, Vikings & Knights II"]', 2, 'Dota 2 is the correct answer.'),
    ('Video Games', 'hard', 'Which game in the "Monster Hunter" series introduced the monster "Gobul"?', '["Monster Hunter Freedom Unite","Monster Hunter Tri","Monster Hunter Generations","Monster Hunter Frontier"]', 1, 'Monster Hunter Tri is the correct answer.'),
    ('Video Games', 'hard', 'What is the name of the main island in PLAYERUNKNOWN''S BATTLEGROUNDS?', '["Marmara","Erangel","Lastovo","Severny"]', 1, 'Erangel is the correct answer.'),
    ('Video Games', 'hard', 'In "Starbound", what is the max HP of the monster "Punchy"?', '["50,000 HP","100 HP","150,000 HP","9,000,000 HP"]', 0, '50,000 HP is the correct answer.'),
    ('Video Games', 'hard', 'Which car did not appear in the 2002 Lego Game: Drome Racers?', '["Wasp","Behemoth","Hornet","Raptor"]', 0, 'Wasp is the correct answer.'),
    ('Video Games', 'hard', 'In "Sonic the Hedgehog 3" for the Sega Genesis, what is the color of the second Chaos Emerald you can get from Special Stages?', '["Blue","Orange","Green","Magenta"]', 1, 'Orange is the correct answer.'),
    ('Video Games', 'hard', 'How many voice channels does the Super Nintendo Entertainment System support?', '["10","12","8","6"]', 2, '8 is the correct answer.'),
    ('Video Games', 'hard', 'In the game Cry of Fear, which enemy can cause the player to kill themselves if they are wielding a loaded firearm?', '["Suicider","Psycho","Citalopram","Drowned"]', 3, 'Drowned is the correct answer.'),
    ('Video Games', 'hard', 'In the Zombies mode of "Call of Duty: Black Ops", what is the "Pack-A-Punched" version of the "Galil" called?', '["Lamentation","Predictive Death Wish","Gabig","Galvanized Atomic Lead Insertion Liquidator"]', 0, 'Lamentation is the correct answer.'),
    ('Video Games', 'hard', 'In the "Call Of Duty: Zombies" map "Origins", where is "Stamin-Up" located?', '["Generator 3","Generator 5","Excavation Site","Generator 4"]', 1, 'Generator 5 is the correct answer.'),
    ('Video Games', 'hard', 'Which video game was recalled for containing a hidden, playable South Park episode?', '["Tony Hawk''s Pro Skater 3","Sonic Adventure","Madden 99","Tiger Woods 99 PGA Tour"]', 3, 'Tiger Woods 99 PGA Tour is the correct answer.'),
    ('Video Games', 'hard', '"Gimmick!" is a Japanese Famicom game that uses a sound chip expansion in the cartridge. What is it called?', '["VRC7","VRC6","MMC5","FME-7"]', 3, 'FME-7 is the correct answer.'),
    ('Video Games', 'hard', 'In Rainbow 6 Siege, what is Mozzie''s real name?', '["Dan Bird","Hugo Sparrow","Mick Seagull","Max Goose"]', 3, 'Max Goose is the correct answer.'),
    ('Video Games', 'hard', 'In "Call Of Duty: Zombies", which map''s opening cutscene shows "Richtofen" killing another version of himself?', '["Shadows Of Evil","Der Eisendrache","The Giant","Moon"]', 2, 'The Giant is the correct answer.'),
    ('Video Games', 'hard', 'Which one of the following titles by Valve is not based on a Community Mod?', '["Ricochet","Day of Defeat","Counter-Strike","Alien Swarm"]', 0, 'Ricochet is the correct answer.'),
    ('Video Games', 'hard', 'What was the first "Call Of Duty: Zombies" map to be directed by Jason Blundell?', '["Buried","Moon","Origins","Mob Of The Dead"]', 3, 'Mob Of The Dead is the correct answer.'),
    ('Video Games', 'hard', 'Which of the four empires in Eve Online was the first to achieve faster than light travel?', '["Minmatar Republic","Amarr Empire","Caldari State","Gallente Federation"]', 1, 'Amarr Empire is the correct answer.'),
    ('Video Games', 'hard', 'The creation of the Entertainment Software Ratings Board (ESRB) is often associated with Mortal Kombat and what FMV video game?', '["Night Trap","Corpse Killer","The Daedalus Encounter","Sewer Shark"]', 0, 'Night Trap is the correct answer.'),
    ('Video Games', 'hard', 'What video game company developed the 2004 racing game "Burnout 3: Takedown"?', '["Rockstar Games","Codemasters","EA Black Box","Criterion Games"]', 3, 'Criterion Games is the correct answer.'),
    ('Video Games', 'hard', 'Which one of these is NOT an official map in Counter-Strike: Global Offensive?', '["de_militia","de_season","de_sugarcane","de_canals"]', 1, 'de_season is the correct answer.'),
    ('Video Games', 'hard', 'How many playable characters are there in Super Smash Bros. for Nintendo 3DS and Wii U?', '["51","58","48","55"]', 1, '58 is the correct answer.'),
    ('Video Games', 'hard', 'Which of these is NOT a possible drink to be made in the game "VA-11 HALL-A: Cyberpunk Bartender Action"?', '["Piano Man","Sour Appletini","Fringe Weaver","Bad Touch"]', 1, 'Sour Appletini is the correct answer.'),
    ('Video Games', 'hard', 'What is the name of the alligator in Where''s My Water?', '["Cranky","Justice","Swampy","Crocky"]', 2, 'Swampy is the correct answer.')
) AS v(topic, difficulty, question_text, options, correct_answer_index, explanation)
WHERE NOT EXISTS (
    SELECT 1 FROM public.questions q WHERE lower(q.question_text) = lower(v.question_text)
);

INSERT INTO public.questions (topic, difficulty, question_text, options, correct_answer_index, explanation)
SELECT v.topic, v.difficulty::public.difficulty_level, v.question_text, v.options::jsonb, v.correct_answer_index, v.explanation
FROM (VALUES
    ('Music', 'easy', 'Which Liverpool rock band recorded iconic albums including Abbey Road and Sgt. Pepper''s Lonely Hearts Club Band?', '["The Rolling Stones","The Beatles","Pink Floyd","Led Zeppelin"]', 1, 'The Beatles recorded both landmark albums largely at Abbey Road Studios.'),
    ('Music', 'easy', 'How many strings does a standard modern acoustic or electric guitar have?', '["4","5","6","8"]', 2, 'Standard guitar tuning uses six strings: E-A-D-G-B-E.'),
    ('Music', 'easy', 'Which British powerhouse vocalist named her studio albums 19, 21, 25, and 30?', '["Adele","Taylor Swift","Beyonce","Dua Lipa"]', 0, 'Adele famously titled her first four albums after milestones in her age.'),
    ('Music', 'easy', 'Which Queen epic famously begins with multi-tracked harmonies asking "Is this the real life? Is this just fantasy?"', '["We Will Rock You","Don''t Stop Me Now","Somebody to Love","Bohemian Rhapsody"]', 3, 'Written by Freddie Mercury, Bohemian Rhapsody fused ballad, opera, and hard rock.'),
    ('Music', 'easy', 'Which brass instrument changes pitch primarily with a telescoping hand slide rather than valves?', '["Trumpet","Trombone","French Horn","Saxophone"]', 1, 'Trombone players vary tubing length smoothly via seven slide positions.'),
    ('Music', 'easy', 'Which group performs the song "Crash into Me"?', '["Phish","The Grateful Dead","Destiny''s Child","Dave Matthews Band"]', 3, 'Dave Matthews Band is the correct answer.'),
    ('Music', 'easy', 'What was the best selling album of 2015?', '["Fetty Wap, Fetty Wap","Justin Bieber, Purpose","Taylor Swift, 1989","Adele, 25"]', 3, 'Adele, 25 is the correct answer.'),
    ('Music', 'easy', 'Which one of these songs did the group "Men At Work" NOT make?', '["Down Under","Safety Dance","It''s a Mistake","Who Can It Be Now?"]', 1, 'Safety Dance is the correct answer.'),
    ('Music', 'easy', 'From which country did the song "Gangnam Style" originate from?', '["China","Japan","South Korea","North Korea"]', 2, 'South Korea is the correct answer.'),
    ('Music', 'easy', 'The "British Invasion" was a cultural phenomenon in music where British boy bands became popular in the USA in what decade?', '["30''s","50''s","60''s","40''s"]', 2, '60''s is the correct answer.'),
    ('Music', 'easy', 'Who is the musical artist who released the hit song, "Love Song," in 2007?', '["Sara Bareilles","Sarah Silverman","Taylor Swift","Katy Perry"]', 0, 'Sara Bareilles is the correct answer.'),
    ('Music', 'easy', 'How many albums did King Gizzard & the Lizard Wizard release in 2017?', '["6","3","2","5"]', 3, '5 is the correct answer.'),
    ('Music', 'easy', 'Which genre of music is John Coltrane primarily associated with?', '["Death Metal","Rock and Roll","Folk","Jazz"]', 3, 'Jazz is the correct answer.'),
    ('Music', 'easy', '''The Safety Dance'' was the biggest hit single for which Canadian act?', '["Crash Test Dummies","Men Without Hats","Broken Social Scene","The Tragically Hip"]', 1, 'Men Without Hats is the correct answer.'),
    ('Music', 'easy', 'Which song on Daft Punk''s "Random Access Memories" features Pharrell Williams?', '["Get Lucky","The Game of Love","Instant Crush","Doin'' It Right"]', 0, 'Get Lucky is the correct answer.'),
    ('Music', 'easy', 'Which of these is the name of a song by Tears for Fears?', '["Shriek","Scream","Shout","Yell"]', 2, 'Shout is the correct answer.'),
    ('Music', 'easy', 'Which Daft Punk album is the song "Harder, Better, Faster, Stronger" from?', '["Homework","Random Access Memories","Discovery","Human After All"]', 2, 'Discovery is the correct answer.'),
    ('Music', 'easy', 'The 2016 song "Starboy" by Canadian singer The Weeknd features which prominent electronic artist?', '["deadmau5","Disclosure","Daft Punk","DJ Shadow"]', 2, 'Daft Punk is the correct answer.'),
    ('Music', 'easy', 'In the Rossini opera, what was the name of ''The Barber of Seville''?', '["Figaro","Angelo","Dave","Fernando"]', 0, 'Figaro is the correct answer.'),
    ('Music', 'easy', 'How many studio albums have the duo Daft Punk released?', '["4","2","5","1"]', 0, '4 is the correct answer.'),
    ('Music', 'easy', 'Which classical composer wrote the "Moonlight Sonata"?', '["Chief Keef","Johannes Brahms","Ludvig Van Beethoven","Wolfgang Amadeus Mozart"]', 2, 'Ludvig Van Beethoven is the correct answer.'),
    ('Music', 'easy', 'Who is the lead singer of Green Day?', '["Mike Dirnt","Sean Hughes","Billie Joe Armstrong","Tré Cool"]', 2, 'Billie Joe Armstrong is the correct answer.'),
    ('Music', 'easy', 'What is the name of Finnish DJ Darude''s hit single released in October 1999?', '["Dust Devil","Sirocco","Khamsin","Sandstorm"]', 3, 'Sandstorm is the correct answer.'),
    ('Music', 'easy', 'What genre of music did the band Type O Negative play?', '["Hard Rock","Gothic Metal","Pop Rock","Thrash Metal"]', 1, 'Gothic Metal is the correct answer.'),
    ('Music', 'easy', 'Who had a 1969 top 5 hit with the song, ''A Boy Named Sue''?', '["Kris Kristofferson","Willie Nelson","Bob Dylan","Johnny Cash"]', 3, 'Johnny Cash is the correct answer.'),
    ('Music', 'easy', 'According to the American rapper Nelly, what should you do when its hot in here?', '["Take off all your clothes","Drink some water","Go skinny dipping","Take a cool shower"]', 0, 'Take off all your clothes is the correct answer.'),
    ('Music', 'easy', 'Who was "Kung Fu Fighting" in 1974?', '["Heatwave","Carl Douglas","Kool & the Gang","The Bee Gees"]', 1, 'Carl Douglas is the correct answer.'),
    ('Music', 'easy', 'Which of these is NOT the name of an album released by English singer-songwriter Adele?', '["25","12","19","21"]', 1, '12 is the correct answer.'),
    ('Music', 'easy', 'What is the best selling album of all time from 1976 to 2018?', '["Thriller","The Dark Side of the Moon","Back in Black","Abbey Road"]', 0, 'Thriller is the correct answer.'),
    ('Music', 'easy', 'Which Nirvana album had a naked baby on the cover?', '["Bleach","Nevermind","Incesticide","In Utero"]', 1, 'Nevermind is the correct answer.')
) AS v(topic, difficulty, question_text, options, correct_answer_index, explanation)
WHERE NOT EXISTS (
    SELECT 1 FROM public.questions q WHERE lower(q.question_text) = lower(v.question_text)
);

INSERT INTO public.questions (topic, difficulty, question_text, options, correct_answer_index, explanation)
SELECT v.topic, v.difficulty::public.difficulty_level, v.question_text, v.options::jsonb, v.correct_answer_index, v.explanation
FROM (VALUES
    ('Music', 'medium', 'Which 1973 Pink Floyd concept album features Storm Thorgerson’s minimalist glass prism cover art?', '["Wish You Were Here","Animals","The Dark Side of the Moon","The Wall"]', 2, 'The Dark Side of the Moon stayed on the Billboard 200 chart for over 900 weeks.'),
    ('Music', 'medium', 'Who won the 2018 Pulitzer Prize for Music with DAMN., becoming the first non-classical or jazz artist honored?', '["Kendrick Lamar","Kanye West","Drake","Childish Gambino"]', 0, 'The Pulitzer board praised DAMN. as a virtuosic song collection capturing modern life.'),
    ('Music', 'medium', 'Which French electronic duo performed behind robotic helmets and created Discovery and Random Access Memories?', '["Justice","Air","Phoenix","Daft Punk"]', 3, 'Thomas Bangalter and Guy-Manuel de Homem-Christo performed as Daft Punk until 2021.'),
    ('Music', 'medium', 'Which iconic Fender electric guitar introduced in 1954 featured a contoured double-cutaway body and three pickups?', '["Les Paul","Telecaster","Stratocaster","Jazzmaster"]', 2, 'The Fender Stratocaster became a favorite of Jimi Hendrix, Eric Clapton, and Nile Rodgers.'),
    ('Music', 'medium', 'Who fronted The Revolution on the 1984 rock-ballad anthem Purple Rain?', '["Stevie Wonder","Prince","Michael Jackson","David Bowie"]', 1, 'Prince starred in the film Purple Rain and won an Academy Award for its score.'),
    ('Music', 'medium', 'What was the name of the Wu-Tang Clan album Martin Shkreli bought for $2 million dollars?', '["The Saga Continues","8 Diagrams","Once Upon a Time in Shaolin","A Better Tomorrow"]', 2, 'Once Upon a Time in Shaolin is the correct answer.'),
    ('Music', 'medium', 'What is the real name of prominent electronic musician Aphex Twin?', '["Richard M. Hall","Richard H. Blackmore","Richard D. James","Richard W. Wright"]', 2, 'Richard D. James is the correct answer.'),
    ('Music', 'medium', 'What year was Red Hot Chill Pepper''s album "Californication" released?', '["1997","2000","1992","1999"]', 3, '1999 is the correct answer.'),
    ('Music', 'medium', 'In what year did US band Weezer release Weezer (The White Album)?', '["2016","2001","2008","2019"]', 0, '2016 is the correct answer.'),
    ('Music', 'medium', 'Which album by American rapper Kanye West contained songs such as "Love Lockdown", "Paranoid" and "Heartless"?', '["808s & Heartbreak","Late Registration","The Life of Pablo","Graduation"]', 0, '808s & Heartbreak is the correct answer.'),
    ('Music', 'medium', 'Who sang backup vocals on Rockwell''s hit 1984 single ''Somebody''s Watching Me''?', '["Michael Jackson","Elton John","Paul McCartney","Prince"]', 0, 'Michael Jackson is the correct answer.'),
    ('Music', 'medium', 'EDM producer Marshmello performs live wearing clothes and a marshmallow mask of what colour?', '["White","Black","Blue","Yellow"]', 0, 'White is the correct answer.'),
    ('Music', 'medium', 'What was Britney Spears'' debut single?', '["(You Drive Me) Crazy","Oops!... I Did It Again","Toxic","...Baby One More Time"]', 3, '...Baby One More Time is the correct answer.'),
    ('Music', 'medium', 'According to their 1974 hit, what were Brownsville Station doing "In The Boys'' Room"?', '["Hangin''","Smokin''","Lovin''","Peein''"]', 1, 'Smokin'' is the correct answer.'),
    ('Music', 'medium', 'What is Fergie''s debut album called?', '["Fergalicious","The Dutchess","Loose","The Sweet Escape"]', 1, 'The Dutchess is the correct answer.'),
    ('Music', 'medium', 'What French artist/band is known for playing on the midi instrument "Launchpad"?', '["Daft Punk","Disclosure","David Guetta","Madeon"]', 3, 'Madeon is the correct answer.'),
    ('Music', 'medium', 'The song "Feel Good Inc." by British band Gorillaz features which hip hop group?', '["Cypress Hill","Public Enemy","De La Soul","OutKast"]', 2, 'De La Soul is the correct answer.'),
    ('Music', 'medium', 'What was Radiohead''s first album?', '["Kid A","Pablo Honey","A Moon Shaped Pool","The Bends"]', 1, 'Pablo Honey is the correct answer.'),
    ('Music', 'medium', 'Which of these is NOT a song featured on Green Day''s 21st Century Breakdown album?', '["¿Viva la Gloria? (Little Girl)","She''s A Rebel","Before The Lobotomy","Know Your Enemy"]', 1, 'She''s A Rebel is the correct answer.'),
    ('Music', 'medium', 'The 2023 Beatles song "Now and Then" originated from an unfinished demo recorded by which Beatle?', '["Paul McCartney","George Harrison","Ringo Starr","John Lennon"]', 3, 'John Lennon is the correct answer.'),
    ('Music', 'medium', 'What was the title of ABBA`s first UK hit single?', '["Waterloo","Fernando","Dancing Queen","Mamma Mia"]', 0, 'Waterloo is the correct answer.'),
    ('Music', 'medium', 'Which artist collaborated with American DJ Dillon Francis to release the song 2016 "Need You"?', '["KRNE","NGHTMRE","LOUDPVCK","DVBBS"]', 1, 'NGHTMRE is the correct answer.'),
    ('Music', 'medium', 'What was Raekwon the Chefs debut solo album?', '["The Lex Diamond Story","Only Built 4 Cuban Linx","The Wild","Shaolin vs Wu-Tang"]', 1, 'Only Built 4 Cuban Linx is the correct answer.'),
    ('Music', 'medium', 'What M83 was featured in Grand Theft Auto V''s radio?', '["Wait","Reunion","Midnight City","Outro"]', 2, 'Midnight City is the correct answer.'),
    ('Music', 'medium', 'Which of these is NOT an album released by The Beatles?', '["The Wall","Abbey Road","Magical Mystery Tour","Revolver"]', 0, 'The Wall is the correct answer.'),
    ('Music', 'medium', 'Which European capital city gives its name to a 1981 song by Ultravox?', '["Berlin","Vienna","Brussels","Paris"]', 1, 'Vienna is the correct answer.'),
    ('Music', 'medium', 'In what year was the smash hit song "Scatman''s World" released?', '["1995","1994","1996","1993"]', 0, '1995 is the correct answer.'),
    ('Music', 'medium', 'The song "Caramelldansen" is commonly mistaken as a Japanese song, what language is the song actually sung in?', '["Chinese","Finnish","Swedish","Hungarian"]', 2, 'Swedish is the correct answer.'),
    ('Music', 'medium', 'What was the name of Pink Floyd''s first studio album?', '["Ummagumma","The Piper at the Gates of Dawn","More","Atom Heart Mother"]', 1, 'The Piper at the Gates of Dawn is the correct answer.'),
    ('Music', 'medium', 'Who is the founder and leader of industrial rock band, ''Nine Inch Nails''?', '["Marilyn Manson","Robin Finck","Josh Homme","Trent Reznor"]', 3, 'Trent Reznor is the correct answer.')
) AS v(topic, difficulty, question_text, options, correct_answer_index, explanation)
WHERE NOT EXISTS (
    SELECT 1 FROM public.questions q WHERE lower(q.question_text) = lower(v.question_text)
);

INSERT INTO public.questions (topic, difficulty, question_text, options, correct_answer_index, explanation)
SELECT v.topic, v.difficulty::public.difficulty_level, v.question_text, v.options::jsonb, v.correct_answer_index, v.explanation
FROM (VALUES
    ('Music', 'hard', 'In classical sheet music, which Italian tempo marking means moderately slow, at an easy walking pace?', '["Presto","Andante","Allegro","Largo"]', 1, 'Derived from the Italian verb andare ("to go"), andante indicates a steady walking tempo.'),
    ('Music', 'hard', 'Which 1959 Miles Davis modal jazz sextet release became the top-selling jazz album in history?', '["A Love Supreme","Time Out","Kind of Blue","Bitches Brew"]', 2, 'Kind of Blue featured John Coltrane, Cannonball Adderley, and Bill Evans.'),
    ('Music', 'hard', 'Which landmark 1966 Beach Boys record did Brian Wilson orchestrate in the studio with the Wrecking Crew?', '["Surfer Girl","Pet Sounds","Smiley Smile","Today!"]', 1, 'Pet Sounds pioneered layered symphonic pop production and influenced Sgt. Pepper.'),
    ('Music', 'hard', 'On a standard full-sized 88-key grand piano, how many total black keys are on the keyboard?', '["32","36","40","52"]', 1, 'An 88-key piano combines 52 white keys and 36 black sharp/flat keys.'),
    ('Music', 'hard', 'Which electronic music pioneer recorded the 1968 Grammy-winning Switched-On Bach using a Moog modular synthesizer?', '["Jean-Michel Jarre","Brian Eno","Vangelis","Wendy Carlos"]', 3, 'Wendy Carlos helped bring modular synthesis to mainstream recordings and film scores.'),
    ('Music', 'hard', 'Artis Leon Ivey Jr. is better known as which rap artist?', '["Ice T","Dr Dre","Coolio","Snoop Dogg"]', 2, 'Coolio is the correct answer.'),
    ('Music', 'hard', 'Where was Nicki Minaj born?', '["Saint Lucia","Haiti","Trinidad and Tobago","Grenada"]', 2, 'Trinidad and Tobago is the correct answer.'),
    ('Music', 'hard', 'Which M83 album is the song "Midnight City" featured in?', '["Before the Dawn Heals Us","Saturdays = Youth","Hurry Up, We''re Dreaming","Junk"]', 2, 'Hurry Up, We''re Dreaming is the correct answer.'),
    ('Music', 'hard', 'Who had a 1981 hit with the song "Japanese Boy"?', '["Aneka","Madonna","Sandra","Toyah"]', 0, 'Aneka is the correct answer.'),
    ('Music', 'hard', 'Chino Moreno is the lead singer of which alternative metal band?', '["Deftones","Type O Negative","Tool","Korn"]', 0, 'Deftones is the correct answer.'),
    ('Music', 'hard', 'Which of these songs is not by Tatsuro Yamashita?', '["Let''s Dance Baby","Merry-Go Round","Love Talkin''","Lucky Lady Feel So Good"]', 3, 'Lucky Lady Feel So Good is the correct answer.'),
    ('Music', 'hard', 'What is Pink Floyd''s first album?', '["The Piper at the Gates of Dawn","Wish You Were Here","The Dark Side of the Moon","Meddle"]', 0, 'The Piper at the Gates of Dawn is the correct answer.'),
    ('Music', 'hard', 'What rock group is named after a gym teacher who taught at the original band members'' high school?', '["Jefferson Airplane","The Byrds","Pink Floyd","Lynyrd Skynyrd"]', 3, 'Lynyrd Skynyrd is the correct answer.'),
    ('Music', 'hard', 'Which company did the animation for Peter Gabriel''s Video Sledgehammer (1986)?', '["Aardman Animations","Illumination Entertainment","VIZ Media","HIT Entertainment"]', 0, 'Aardman Animations is the correct answer.'),
    ('Music', 'hard', 'Electronic artists Boys Noize and Skrillex have collaborated and released tracks under what name?', '["Dog Blood","Noisia","Jack Ü","What So Not"]', 0, 'Dog Blood is the correct answer.'),
    ('Music', 'hard', 'Dallon Weekes, former touring basist of Panic! At the Disco, created his own band in 2016 called...', '["Run Away From The People","Where Did You All Come From?","Cheats At Hide And Seek","I Don''t Know How But They Found Me"]', 3, 'I Don''t Know How But They Found Me is the correct answer.'),
    ('Music', 'hard', 'Which member of the English band "The xx" released their solo album "In Colour" in 2015?', '["Romy Madley Croft","Jamie xx","Baria Qureshi","Oliver Sim"]', 1, 'Jamie xx is the correct answer.'),
    ('Music', 'hard', 'What year was Huun Huur Tu''s album Altai Sayan Tandy-Uula released?', '["2004","2010","2006","1993"]', 0, '2004 is the correct answer.'),
    ('Music', 'hard', 'Which lyric is about Red Hot Chili Peppers frontman Anthony Kiedis?', '["\"You used to be so warm and affectionate...but now you''re quick to get into your regret\"","\"And I liked the dimple in your chin / Your pale blue eyes\"","\"A rainy Lithuanian / Is dancing as an Indian\"","\"Fly away on, my zephyr / I feel it more than ever\""]', 2, '"A rainy Lithuanian / Is dancing as an Indian" is the correct answer.'),
    ('Music', 'hard', 'What year was Min Yoongi from South Korea boy band "BTS" born in?', '["1992","1994","1993","1995"]', 2, '1993 is the correct answer.'),
    ('Music', 'hard', 'Who was not in the band "The Smiths"?', '["Martin Chambers","Andy Rourke","Mike Joyce","Morrissey"]', 0, 'Martin Chambers is the correct answer.'),
    ('Music', 'hard', 'What was the progressive rock band Rush''s first single?', '["Not Fade Away","Owner of a Lonely Heart","Tom Sawyer","Working Man"]', 0, 'Not Fade Away is the correct answer.'),
    ('Music', 'hard', 'Which of the music artists did NOT perform in the Live Aid concert in Wembley Stadium, London in 1985?', '["Elton John","The Rolling Stones","David Bowie","Queen"]', 1, 'The Rolling Stones is the correct answer.'),
    ('Music', 'hard', 'What song originally performed by The Bee Gees in 1978 had a cover version by Steps 20 years later?', '["You Should Be Dancing","Tragedy","Stayin'' Alive","Night Fever"]', 1, 'Tragedy is the correct answer.'),
    ('Music', 'hard', 'What year did Dire Straits''s Song "Money for Nothing" release?', '["1985","1973","1980","1991"]', 0, '1985 is the correct answer.'),
    ('Music', 'hard', 'Which of the following is NOT a real song from the band Thousand Foot Krutch?', '["Limitless Fury","Give Up The Ghost","Down","Let The Sparks Fly"]', 0, 'Limitless Fury is the correct answer.'),
    ('Music', 'hard', 'Who designed the album cover for True Romance, an album by Estelle?', '["Matt Burnett","Ben Leven","Ian Jones Quartey","Rebecca Sugar"]', 3, 'Rebecca Sugar is the correct answer.'),
    ('Music', 'hard', 'What is the stage name of New Zealand singer Phillipa "Pip" Brown?', '["Ladyhawke","Kesha","Lorde","Anika Moa"]', 0, 'Ladyhawke is the correct answer.'),
    ('Music', 'hard', 'What is the name of the song by Beyoncé and Alejandro Fernández released in 2007?', '["La ultima vez","Hasta Dondes Estes","Amor Gitano","Rocket"]', 2, 'Amor Gitano is the correct answer.'),
    ('Music', 'hard', 'Pete Townshend collaborated with which famous guitarist for an event at Brixton Academy in 1985?', '["Mark Knopfler","Eric Clapton","David Gilmour","Jimmy Page"]', 2, 'David Gilmour is the correct answer.')
) AS v(topic, difficulty, question_text, options, correct_answer_index, explanation)
WHERE NOT EXISTS (
    SELECT 1 FROM public.questions q WHERE lower(q.question_text) = lower(v.question_text)
);

INSERT INTO public.questions (topic, difficulty, question_text, options, correct_answer_index, explanation)
SELECT v.topic, v.difficulty::public.difficulty_level, v.question_text, v.options::jsonb, v.correct_answer_index, v.explanation
FROM (VALUES
    ('Anime & Manga', 'easy', 'In Naruto, what energetic Hidden Leaf ninja constantly declares his dream of becoming Hokage?', '["Sasuke Uchiha","Naruto Uzumaki","Kakashi Hatake","Ichigo Kurosaki"]', 1, 'Naruto Uzumaki eventually achieves his dream as the Seventh Hokage.'),
    ('Anime & Manga', 'easy', 'What supernatural notebook discovered by Light Yagami kills anyone whose name is written inside?', '["Grimoire","Shinigami Scroll","Death Note","Soul Tome"]', 2, 'The Death Note originally belongs to the boredom-driven Shinigami named Ryuk.'),
    ('Anime & Manga', 'easy', 'Who is the rubber-bodied captain leading the Straw Hat Pirates in One Piece?', '["Monkey D. Luffy","Roronoa Zoro","Portgas D. Ace","Trafalgar Law"]', 0, 'Monkey D. Luffy gained elasticity after eating the Gum-Gum Devil Fruit.'),
    ('Anime & Manga', 'easy', 'Which Oscar-winning Studio Ghibli film traps young Chihiro inside a spirit bathhouse run by Yubaba?', '["My Neighbor Totoro","Princess Mononoke","Howl''s Moving Castle","Spirited Away"]', 3, 'Spirited Away (2001) directed by Hayao Miyazaki won the Academy Award for Best Animated Feature.'),
    ('Anime & Manga', 'easy', 'In Dragon Ball, how many crystal Dragon Balls must be united to summon Shenron?', '["Five","Seven","Nine","Twelve"]', 1, 'Seven numbered stars mark the Dragon Balls needed to call forth the Eternal Dragon.'),
    ('Anime & Manga', 'easy', 'What color is Ryūko Matoi''s half of the Scissor Blade in the anime Kill la KIll?', '["Purple","Red","Blue","Green"]', 1, 'Red is the correct answer.'),
    ('Anime & Manga', 'easy', 'In Digimon, what is the Japanese name for the final evolutionary stage?', '["Mega","Champion","Ultimate","Adult"]', 2, 'Ultimate is the correct answer.'),
    ('Anime & Manga', 'easy', 'In Ms. Kobayashi''s Dragon Maid, who is Kobayashi''s maid?', '["Lucoa","Elma","Kanna","Tohru"]', 3, 'Tohru is the correct answer.'),
    ('Anime & Manga', 'easy', 'In the anime Black Butler, who is betrothed to be married to Ciel Phantomhive?', '["Angelina Dalles","Alexis Leon Midford","Rachel Phantomhive","Elizabeth Midford"]', 3, 'Elizabeth Midford is the correct answer.'),
    ('Anime & Manga', 'easy', 'In "Inuyasha", what are the heros are looking to collect?', '["Sacred Stones","Dragon Balls","Jewel Shards","Rave Stones"]', 2, 'Jewel Shards is the correct answer.'),
    ('Anime & Manga', 'easy', 'What''s the English Dub Name of "Smile Precure"?', '["Sparkle Girls","Power Princesses","Glitter Force","Fairy Tale Patrol"]', 2, 'Glitter Force is the correct answer.'),
    ('Anime & Manga', 'easy', 'In "Fairy Tail", what is the nickname of Natsu Dragneel?', '["The Dragon Slayer","The Dragon","The Demon","The Salamander"]', 3, 'The Salamander is the correct answer.'),
    ('Anime & Manga', 'easy', 'In the 2012 animated film "Wolf Children", what are the names of the wolf children?', '["Chuck & Anna","Ame & Hana","Ame & Yuki","Hana & Yuki"]', 2, 'Ame & Yuki is the correct answer.'),
    ('Anime & Manga', 'easy', 'In the anime Noragami who is one of the main protagonists?', '["Yukine","Mineha","Mayu","Karuha"]', 0, 'Yukine is the correct answer.'),
    ('Anime & Manga', 'easy', 'The two main characters of "No Game No Life", Sora and Shiro, together go by what name?', '["Blank","Disboard","Warbeasts","Immanity"]', 0, 'Blank is the correct answer.'),
    ('Anime & Manga', 'easy', 'Which part from the JoJo''s Bizarre Adventure manga is about a horse race across America?', '["Part 6: Stone Ocean","Part 7: Steel Ball Run","Part 5: Golden Wind","Part 3: Stardust Crusaders"]', 1, 'Part 7: Steel Ball Run is the correct answer.'),
    ('Anime & Manga', 'easy', 'Who is the true moon princess in Sailor Moon?', '["Sailor Venus","Sailor Moon","Sailor Mars","Sailor Jupiter"]', 1, 'Sailor Moon is the correct answer.'),
    ('Anime & Manga', 'easy', 'What caused the titular mascot of Yo-Kai Watch, Jibanyan, to become a yokai?', '["Being run over by a truck","Through a magical ritual","Ate one too many chocobars","When he put on the harmaki"]', 0, 'Being run over by a truck is the correct answer.'),
    ('Anime & Manga', 'easy', 'In "One Piece," what color is Tony Tony Chopper''s nose?', '["Red","Blue","Grey","Black"]', 1, 'Blue is the correct answer.'),
    ('Anime & Manga', 'easy', 'On what medium was "Clannad" first created?', '["Anime","Manga","Light novel","Visual novel"]', 3, 'Visual novel is the correct answer.'),
    ('Anime & Manga', 'easy', 'What was Ash Ketchum''s second Pokemon?', '["Pidgey","Caterpie","Charmander","Pikachu"]', 1, 'Caterpie is the correct answer.'),
    ('Anime & Manga', 'easy', 'Which of the following originated as a manga?', '["High School DxD","Akira","Cowboy Bebop","Gurren Lagann"]', 1, 'Akira is the correct answer.'),
    ('Anime & Manga', 'easy', 'Who was given the title "Full Metal" in the anime series "Full Metal Alchemist"?', '["Edward Elric","Van Hohenheim","Izumi Curtis","Alphonse Elric"]', 0, 'Edward Elric is the correct answer.'),
    ('Anime & Manga', 'easy', 'Which Pokémon and it''s evolutions were banned from appearing in a main role after the Episode 38 Incident?', '["The Elekid Line","The Pikachu Line","The Porygon Line","The Magby Line"]', 2, 'The Porygon Line is the correct answer.'),
    ('Anime & Manga', 'easy', 'In the anime "My Hero Academia", which character is shown with the ability to manipulate gravity?', '["Bakugo","Deku","Asui","Uraraka"]', 3, 'Uraraka is the correct answer.'),
    ('Anime & Manga', 'easy', 'How many "JoJos" that are protagonists are there in the series "Jojo''s Bizarre Adventure"?', '["5+","8+","6+","4+"]', 1, '8+ is the correct answer.'),
    ('Anime & Manga', 'easy', 'What name is the main character Chihiro given in the 2001 movie "Spirited Away"?', '["Hyaku (Hundred)","Ichiman (Ten thousand)","Sen (Thousand)","Juu (Ten)"]', 2, 'Sen (Thousand) is the correct answer.'),
    ('Anime & Manga', 'easy', 'The name of Junko Enoshima''s imposter at the beginning of Danganronpa: Trigger Happy Havoc is?', '["Ryota Mitarai","Ultimate Imposter","Komaru Naegi","Mukuro Ikusaba"]', 3, 'Mukuro Ikusaba is the correct answer.'),
    ('Anime & Manga', 'easy', 'What is the last name of Edward and Alphonse in the Fullmetal Alchemist series.', '["Elwood","Ellis","Eliek","Elric"]', 3, 'Elric is the correct answer.'),
    ('Anime & Manga', 'easy', 'Kirito and Asuna are main characters from which anime?', '["Fairy Tail","Sword Art Online","One Piece","Death Note"]', 1, 'Sword Art Online is the correct answer.')
) AS v(topic, difficulty, question_text, options, correct_answer_index, explanation)
WHERE NOT EXISTS (
    SELECT 1 FROM public.questions q WHERE lower(q.question_text) = lower(v.question_text)
);

INSERT INTO public.questions (topic, difficulty, question_text, options, correct_answer_index, explanation)
SELECT v.topic, v.difficulty::public.difficulty_level, v.question_text, v.options::jsonb, v.correct_answer_index, v.explanation
FROM (VALUES
    ('Anime & Manga', 'medium', 'Which manga author created Fullmetal Alchemist, telling the journey of Edward and Alphonse Elric?', '["Hiromu Arakawa","Tite Kubo","Kohei Horikoshi","Yoshihiro Togashi"]', 0, 'Hiromu Arakawa serialized Fullmetal Alchemist from 2001 to 2010.'),
    ('Anime & Manga', 'medium', 'In Attack on Titan, what military branch ventures outside the Walls to battle Titans directly?', '["Garrison Regiment","Military Police","Scout Regiment","Marleyan Corps"]', 2, 'Known as the Survey Corps or Scout Regiment, their emblem bears the Wings of Freedom.'),
    ('Anime & Manga', 'medium', 'Which 1998 jazz-infused space western anime follows bounty hunters Spike Spiegel and Jet Black?', '["Trigun","Outlaw Star","Samurai Champloo","Cowboy Bebop"]', 3, 'Directed by Shinichiro Watanabe, Cowboy Bebop features a score by Yoko Kanno.'),
    ('Anime & Manga', 'medium', 'In Demon Slayer, which Breathing Style does Tanjiro Kamado first learn from trainer Sakonji Urokodaki?', '["Flame Breathing","Water Breathing","Thunder Breathing","Wind Breathing"]', 1, 'Tanjiro masters all ten classic forms of Water Breathing before unlocking Hinokami Kagura.'),
    ('Anime & Manga', 'medium', 'What transferable Quirk does All Might pass down to Izuku Midoriya in My Hero Academia?', '["All For One","Half-Cold Half-Hot","One For All","Explosion"]', 2, 'One For All passes stockpiled strength across generations to oppose All For One.'),
    ('Anime & Manga', 'medium', 'The main antagonist of the second part of JoJo''s Bizarre Adventure is which of the following?', '["Wired Beck","Santana","Erina Joestar","Kars"]', 3, 'Kars is the correct answer.'),
    ('Anime & Manga', 'medium', 'What is the name of the protagonist of the 2017 anime "Land of the Lustrous"?', '["Cinnabar","Watermelon Tourmaline","Padparadscha","Phosphophyllite"]', 3, 'Phosphophyllite is the correct answer.'),
    ('Anime & Manga', 'medium', 'In "Shakugan no Shana" what was the Shana usually referred as?', '["Shana","Flame Haze","Flame-Haired Burning-Eyed Haze","Flame-Haired Burning-Eyed Hunter"]', 3, 'Flame-Haired Burning-Eyed Hunter is the correct answer.'),
    ('Anime & Manga', 'medium', 'Which studio made Cowboy Bebop?', '["Pierriot","Bones","Madhouse","Sunrise"]', 3, 'Sunrise is the correct answer.'),
    ('Anime & Manga', 'medium', 'The main protagonist of the fourth part of JoJo''s Bizarre Adventure is which of the following?', '["Koichi Hirose","Yoshikage kira","Josuke Higashikata","Joey JoJo"]', 2, 'Josuke Higashikata is the correct answer.'),
    ('Anime & Manga', 'medium', 'In the series JoJo''s Bizarre Adventure, which main character makes the greatest number of recurring appearances?', '["Giorno Giovanna","Jotaro Kujo","Josuke Higashikata","Joseph Joestar"]', 1, 'Jotaro Kujo is the correct answer.'),
    ('Anime & Manga', 'medium', 'What year did "Attack on Titan" Season 2 begin airing?', '["2019","2020","2017","2018"]', 2, '2017 is the correct answer.'),
    ('Anime & Manga', 'medium', 'In "JoJo''s Bizarre Adventure: Stardust Crusaders", what is the last name of the protagonist Jotaro?', '["Higashikata","Kujo","Cujoh","Joestar"]', 1, 'Kujo is the correct answer.'),
    ('Anime & Manga', 'medium', 'Which one of these Manga titles was not created by Urasawa Naoki?', '["Monster","My Father''s Journal","Billy Bat","20th Century Boys"]', 1, 'My Father''s Journal is the correct answer.'),
    ('Anime & Manga', 'medium', 'In the anime, "Super Sonico", what is Super Sonico''s favorite food?', '["Pizza","Macroons","Chips","Ice Cream"]', 1, 'Macroons is the correct answer.'),
    ('Anime & Manga', 'medium', 'In JoJo''s Bizarre Adventure, which character is able to accelerate time?', '["Enrico Pucci","Kujo Jotaro","Jotaro Kujo","Jolyne Cujoh"]', 0, 'Enrico Pucci is the correct answer.'),
    ('Anime & Manga', 'medium', 'Which of the stands from "JoJo''s Bizarre Adventure" mimics the likeness of a tomato?', '["Cream Starter","Pearl Jam","Nut King Call","Red Hot Chili Pepper"]', 1, 'Pearl Jam is the correct answer.'),
    ('Anime & Manga', 'medium', 'Which of these is not a world in the anime "Buddyfight"?', '["Star Dragon World","Dragon World","Ancient Dragon World","Darkness Dragon World"]', 2, 'Ancient Dragon World is the correct answer.'),
    ('Anime & Manga', 'medium', 'In the anime "Gintama" which accessory/article of clothing is the character Shinpachi commonly referred to as?', '["Nose Ring","T-Shirt","Glasses","Underwear"]', 2, 'Glasses is the correct answer.'),
    ('Anime & Manga', 'medium', 'What was the reason for the banning of episode 35 of the "Pokémon Original Series" Anime?', '["Jynx","Flashing Images","Strong Violence","Gun Usage"]', 3, 'Gun Usage is the correct answer.'),
    ('Anime & Manga', 'medium', 'Which animation studio animated the 2016 anime "Mob Psycho 100"?', '["Bones","A-1 Pictures","Shaft","Madhouse"]', 0, 'Bones is the correct answer.'),
    ('Anime & Manga', 'medium', 'What song plays in the ending credits of the anime "Ergo Proxy"?', '["Mad World","Sadistic Summer","Bittersweet Symphony","Paranoid Android"]', 3, 'Paranoid Android is the correct answer.'),
    ('Anime & Manga', 'medium', 'The heroine of "Humanity Has Declined" is a mediator between humans and what?', '["Elves","The Earth","Fairies","Animals"]', 2, 'Fairies is the correct answer.'),
    ('Anime & Manga', 'medium', 'In JoJo''s Bizarre Adventure, who says "Yare yare daze"?', '["Joseph Joestar","Jotaro Kujo","Jolyne Cujoh","Koichi Hirose"]', 1, 'Jotaro Kujo is the correct answer.'),
    ('Anime & Manga', 'medium', 'Which of the following films was NOT directed by Hayao Miyazaki?', '["Spirited Away","Princess Mononoke","Wolf Children","Kiki''s Delivery Service"]', 2, 'Wolf Children is the correct answer.'),
    ('Anime & Manga', 'medium', 'In Dragon Ball Z, who was the first character to go Super Saiyan 2?', '["Gohan","Trunks","Vegeta","Goku"]', 0, 'Gohan is the correct answer.'),
    ('Anime & Manga', 'medium', 'In the ADV (English) Dub of the anime "Ghost Stories", which character is portrayed as a Pentacostal Christian?', '["Hajime Aoyama","Mio Itai","Momoko Koigakubo","Satsuki Miyanoshita"]', 2, 'Momoko Koigakubo is the correct answer.'),
    ('Anime & Manga', 'medium', 'On what date did the original "Fruits Basket" anime air in Japan?', '["July 5th, 2001","December 27th, 2001","November 1st, 2006","October 11th, 2001"]', 0, 'July 5th, 2001 is the correct answer.'),
    ('Anime & Manga', 'medium', 'In "To Love-Ru: Darkness", which of the girls attempt making a harem for Rito Yuuki?', '["Yami (Golden Darkness)","Momo Deviluke","Haruna Sairenji","Mea Kurosaki"]', 1, 'Momo Deviluke is the correct answer.'),
    ('Anime & Manga', 'medium', 'What studio animated Ouran High School Host Club?', '["xebec","Kyoto Animation","Production I.G","Bones"]', 3, 'Bones is the correct answer.')
) AS v(topic, difficulty, question_text, options, correct_answer_index, explanation)
WHERE NOT EXISTS (
    SELECT 1 FROM public.questions q WHERE lower(q.question_text) = lower(v.question_text)
);

INSERT INTO public.questions (topic, difficulty, question_text, options, correct_answer_index, explanation)
SELECT v.topic, v.difficulty::public.difficulty_level, v.question_text, v.options::jsonb, v.correct_answer_index, v.explanation
FROM (VALUES
    ('Anime & Manga', 'hard', 'In Neon Genesis Evangelion, what paramilitary agency directed by Gendo Ikari deploys Eva units against the Angels?', '["SEELE","NERV","GEHIRN","MAGI"]', 1, 'NERV operates out of the subterranean GeoFront beneath Tokyo-3.'),
    ('Anime & Manga', 'hard', 'Which Kyoto Animation drama follows a former child soldier working as an Auto Memory Doll writing heartfelt letters?', '["Clannad","K-On!","Violet Evergarden","Hyouka"]', 2, 'Violet Evergarden won acclaim for its detailed hand-painted animation and emotional storytelling.'),
    ('Anime & Manga', 'hard', 'Who wrote the original cyberpunk manga Akira and directed its groundbreaking 1988 animated film?', '["Katsuhiro Otomo","Mamoru Oshii","Satoshi Kon","Hideaki Anno"]', 0, 'Katsuhiro Otomo set Akira in Neo-Tokyo following a psychic cataclysm.'),
    ('Anime & Manga', 'hard', 'In Hunter x Hunter, which Nen aura type alters aura into elemental properties like Killua''s lightning?', '["Enhancement","Emission","Conjuration","Transmutation"]', 3, 'Transmuters like Killua Zoldyck and Hisoka reshape their aura’s physical traits.'),
    ('Anime & Manga', 'hard', 'Which renowned mangaka penned both the psychological thriller Monster and mystery epic 20th Century Boys?', '["Junji Ito","Naoki Urasawa","Kentaro Miura","Takehiko Inoue"]', 1, 'Naoki Urasawa is also famous for Pluto and Yawara!.'),
    ('Anime & Manga', 'hard', 'In the anime Initial D, how does Takumi Fujiwara describe a drift?', '["''. . . the front tires slide so the car won''t face the inside''","''. . . the wheels lose traction, making the car slide sideways''","''. . . you turn a lot''","''. . . the car oversteers through a curve, causing it to turn faster''"]', 0, '''. . . the front tires slide so the car won''t face the inside'' is the correct answer.'),
    ('Anime & Manga', 'hard', 'In "One Piece", what does "the Pirate King" mean to the captain of the Straw Hat Pirates?', '["Freedom","Friendship","Adventure","Promise"]', 0, 'Freedom is the correct answer.'),
    ('Anime & Manga', 'hard', 'In the Overlord Anime who was Cocytus made by?', '["Ulbert Alain Odle","Warrior Takemikazuchi","Peroroncino","Bukubukuchagama"]', 1, 'Warrior Takemikazuchi is the correct answer.'),
    ('Anime & Manga', 'hard', 'Which animation studio produced the anime adaptation of "xxxHolic"?', '["Kyoto Animation","Sunrise","Xebec","Production I.G"]', 3, 'Production I.G is the correct answer.'),
    ('Anime & Manga', 'hard', 'Which of these names are not a character of JoJo''s Bizarre Adventure?', '["JoJo Kikasu","George Joestar","Jean-Pierre Polnareff","Risotto Nero"]', 0, 'JoJo Kikasu is the correct answer.'),
    ('Anime & Manga', 'hard', '"Silhouette", a song performed by the group ''KANA-BOON'' is featured as the sixteenth opening of which anime?', '["Gurren Lagann","One Piece","Naruto: Shippūden","Naruto"]', 2, 'Naruto: Shippūden is the correct answer.'),
    ('Anime & Manga', 'hard', 'Who was the Director of the 1988 Anime film "Grave of the Fireflies"?', '["Sunao Katabuchi","Satoshi Kon","Hayao Miyazaki","Isao Takahata"]', 3, 'Isao Takahata is the correct answer.'),
    ('Anime & Manga', 'hard', 'In the "Dragon Ball" franchise, what is the name of Goku''s brother?', '["Bardock","Raditz","Gohan","Vegeta"]', 1, 'Raditz is the correct answer.'),
    ('Anime & Manga', 'hard', 'In "One Piece", who confirms the existence of the legendary treasure, One Piece?', '["Pirate King Gol D Roger","Edward \"Whitebeard\" Newgate","Former Marine Fleet Admiral Sengoku","Silvers Rayleigh"]', 1, 'Edward "Whitebeard" Newgate is the correct answer.'),
    ('Anime & Manga', 'hard', 'Which one of these characters is from "Legendz : Tale of the Dragon Kings"?', '["Shiron","Drum","Axia","Jack"]', 0, 'Shiron is the correct answer.'),
    ('Anime & Manga', 'hard', 'Which person from "JoJo''s Bizarre Adventure" does NOT house a reference to a band, artist, or song earlier than 1980?', '["Johnny Joestar","Giorno Giovanna","Josuke Higashikata","Jolyne Cujoh"]', 1, 'Giorno Giovanna is the correct answer.'),
    ('Anime & Manga', 'hard', 'In "Hunter x Hunter", what are members in Killua''s family known for being?', '["Ninjas","Hunters","Bandits","Assassins"]', 3, 'Assassins is the correct answer.'),
    ('Anime & Manga', 'hard', 'In the anime, Full Metal Panic!, who is Kaname''s best friend?', '["Melissa Mao","Teletha \"Tessa\" Testarossa","Kyoko Tokiwa","Ren Mikihara"]', 2, 'Kyoko Tokiwa is the correct answer.'),
    ('Anime & Manga', 'hard', 'Who was the Author of the manga Uzumaki?', '["Masashi Kishimoto","Noboru Takahashi","Junji Ito","Akira Toriyama"]', 2, 'Junji Ito is the correct answer.'),
    ('Anime & Manga', 'hard', 'Which animation studio produced "Sword Art Online"?', '["Kyoto Animation","Silver Link","A-1 Pictures","Production I.G"]', 2, 'A-1 Pictures is the correct answer.'),
    ('Anime & Manga', 'hard', 'In the first episode of Yu-Gi-Oh: Duel Monsters, what book is Seto Kaiba seen reading at Domino High School?', '["Beyond Good and Evil","Thus Spoke Zarathustra","The Republic","Meditations"]', 1, 'Thus Spoke Zarathustra is the correct answer.'),
    ('Anime & Manga', 'hard', 'Which animation studio animated "To Love-Ru"?', '["Xebec","Sunrise","Trigger","Kyoto Animation"]', 0, 'Xebec is the correct answer.'),
    ('Anime & Manga', 'hard', 'The "To Love-Ru" Manga was started in what year?', '["2004","2006","2007","2005"]', 1, '2006 is the correct answer.'),
    ('Anime & Manga', 'hard', 'In the Naruto manga, what is the last name of Tsunade?', '["Haruno","Senju","Uzumaki","Yamanaka"]', 1, 'Senju is the correct answer.'),
    ('Anime & Manga', 'hard', 'Which of these anime have over 7,500 episodes?', '["One Piece","Chibi Maruko-chan","Naruto","Sazae-san"]', 3, 'Sazae-san is the correct answer.'),
    ('Anime & Manga', 'hard', 'In "Highschool of the Dead", where did Komuro and Saeko establish to meet after the bus explosion?', '["Komuro''s House","On The Main Bridge","Eastern Police Station","The Center Mall"]', 2, 'Eastern Police Station is the correct answer.'),
    ('Anime & Manga', 'hard', 'In the superhero anime, "One Punch Man", what is the main protagonist''s Hero name?', '["Caped Baldy","Justice Puncher","Mad Boxer","Strong Fist"]', 0, 'Caped Baldy is the correct answer.'),
    ('Anime & Manga', 'hard', 'What is the name of the school in the anime and manga "Gosick"?', '["St. Bernadette","St. Marguerite","St. Augustine","St. Mary"]', 1, 'St. Marguerite is the correct answer.'),
    ('Anime & Manga', 'hard', 'Who was the Author of the manga Monster Hunter Orage?', '["Shin Yamamoto","Keiichi Hikami","Hiro Mashima","Hirohiko Araki"]', 2, 'Hiro Mashima is the correct answer.'),
    ('Anime & Manga', 'hard', 'In which manga did the "404 Girl" from 4chan originate from?', '["Clover","Yotsuba&!","Azumanga Daioh","Lucky Star"]', 1, 'Yotsuba&! is the correct answer.')
) AS v(topic, difficulty, question_text, options, correct_answer_index, explanation)
WHERE NOT EXISTS (
    SELECT 1 FROM public.questions q WHERE lower(q.question_text) = lower(v.question_text)
);

INSERT INTO public.questions (topic, difficulty, question_text, options, correct_answer_index, explanation)
SELECT v.topic, v.difficulty::public.difficulty_level, v.question_text, v.options::jsonb, v.correct_answer_index, v.explanation
FROM (VALUES
    ('Mythology', 'easy', 'In Greek mythology, which Olympian god rules Mount Olympus and hurls thunderbolts?', '["Poseidon","Hades","Zeus","Apollo"]', 2, 'Zeus drew lots with Poseidon and Hades to claim dominion over the sky and heavens.'),
    ('Mythology', 'easy', 'What is the name of the dwarven-forged hammer wielded by Thor in Norse mythology?', '["Gungnir","Mjolnir","Gram","Stormbreaker"]', 1, 'Forged by dwarven brothers Brokkr and Sindri, Mjolnir returns to Thor when thrown.'),
    ('Mythology', 'easy', 'In ancient Egyptian myth, which jackal-headed deity guards graves and guides souls to judgment?', '["Anubis","Horus","Ra","Set"]', 0, 'Anubis oversaw mummification rites and calibrated the scales in the Hall of Two Truths.'),
    ('Mythology', 'easy', 'Which Greek demigod hero completed Twelve Labors starting with slaying the Nemean Lion?', '["Perseus","Theseus","Achilles","Heracles"]', 3, 'Heracles (known to Romans as Hercules) served King Eurystheus for twelve years.'),
    ('Mythology', 'easy', 'In Arthurian legend, what famed sword is linked to King Arthur’s rightful sovereignty over Britain?', '["Durandal","Excalibur","Joyeuse","Kusanagi"]', 1, 'In many accounts Arthur receives Excalibur from the Lady of the Lake.'),
    ('Mythology', 'easy', 'In Greek mythology, what winged horse sprang forth when Perseus severed the head of Medusa?', '["Pegasus","Chiron","Arion","Bucephalus"]', 0, 'Pegasus was later tamed by Bellerophon using a golden bridle gifted by Athena.'),
    ('Mythology', 'easy', 'Which swift Olympian god wore winged sandals and guided travelers as divine messenger?', '["Ares","Apollo","Hermes","Hephaestus"]', 2, 'Hermes carried the serpent-entwined caduceus staff across realms.'),
    ('Mythology', 'easy', 'What half-human, half-bull monster was imprisoned inside the Cretan Labyrinth until slain by Theseus?', '["Centaur","Satyr","Cyclops","Minotaur"]', 3, 'Ariadne gave Theseus a spool of thread to find his way back out of the Labyrinth.'),
    ('Mythology', 'easy', 'Who is the shape-shifting Norse trickster god associated with mischief and father of Fenrir and Hel?', '["Odin","Loki","Baldur","Heimdall"]', 1, 'Loki often gets the Aesir into dangerous bargains before helping—or opposing—them.'),
    ('Mythology', 'easy', 'In Greek mythology, which goddess of wisdom and strategic warfare emerged fully armed from Zeus''s forehead?', '["Athena","Artemis","Hera","Aphrodite"]', 0, 'Athena gifted the olive tree to become patron deity of Athens.'),
    ('Mythology', 'easy', 'Which mythical radiant bird lives for centuries before igniting into flames and rising reborn from its own ashes?', '["Griffin","Phoenix","Roc","Simurgh"]', 1, 'The Phoenix symbolizes cyclic renewal across ancient Greek and Egyptian lore.'),
    ('Mythology', 'easy', 'In Greek mythology, which brother of Zeus rules the shadowy realm of the Underworld alongside Persephone?', '["Poseidon","Tartarus","Hades","Cronus"]', 2, 'Hades possessed the Helm of Darkness, turning its wearer invisible.'),
    ('Mythology', 'easy', 'In Roman founding myth, twin infants Romulus and Remus were famously cared for by what wild animal?', '["A lioness","A she-wolf","An eagle","A stag"]', 1, 'A bronze Capitoline Wolf sculpture became an enduring emblem of Rome.'),
    ('Mythology', 'easy', 'In Norse myth, what glowing rainbow bridge spans between Earth (Midgard) and the realm of the gods (Asgard)?', '["Ginnungagap","Bifrost","Fensalir","Niflheim"]', 1, 'The vigilant watchman Heimdall guards the Bifrost entrance.'),
    ('Mythology', 'easy', 'What happens to anyone who locks eyes directly with the snake-haired Gorgon Medusa?', '["They lose all memory","They turn to stone","They fall into eternal sleep","They turn invisible"]', 1, 'Perseus used his polished bronze shield as a mirror to strike Medusa safely.'),
    ('Mythology', 'easy', 'What weakpoint of Achilles was expoited by the Trojan prince, Paris?', '["Neck","Back","Heel","Calf"]', 2, 'Heel is the correct answer.'),
    ('Mythology', 'easy', 'This Greek goddess''s name was chosen for the dwarf planet responsible for discord on Pluto''s classification amongst astronomers.', '["Dysnomia","Charon","Ceres","Eris"]', 3, 'Eris is the correct answer.'),
    ('Mythology', 'easy', 'Which of these mythological creatures is said to be half-man and half-horse?', '["Gorgon","Centaur","Minotaur","Pegasus"]', 1, 'Centaur is the correct answer.'),
    ('Mythology', 'easy', 'How many heads does Cerberus have?', '["3","1","2","5"]', 0, '3 is the correct answer.'),
    ('Mythology', 'easy', 'Which Greek & Roman god was known as the god of music, truth and prophecy, healing, the sun and light, plague, poetry, and more?', '["Aphrodite","Athena","Apollo","Artemis"]', 2, 'Apollo is the correct answer.'),
    ('Mythology', 'easy', 'What mythology did the god "Apollo" come from?', '["Greek, Roman and Norse","Greek and Chinese","Roman and Spanish","Greek and Roman"]', 3, 'Greek and Roman is the correct answer.'),
    ('Mythology', 'easy', 'Which figure from Greek mythology traveled to the underworld to return his wife Eurydice to the land of the living?', '["Orpheus","Hercules","Daedalus","Perseus"]', 0, 'Orpheus is the correct answer.'),
    ('Mythology', 'easy', 'Who in Greek mythology, who led the Argonauts in search of the Golden Fleece?', '["Castor","Odysseus","Jason","Daedalus"]', 2, 'Jason is the correct answer.'),
    ('Mythology', 'easy', 'The ancient Roman god of war was commonly known as which of the following?', '["Juno","Jupiter","Ares","Mars"]', 3, 'Mars is the correct answer.'),
    ('Mythology', 'easy', 'Which of the following is not true about the life of Tiresias?', '["Hera blinded him after he agreed with Zeus in an argument","Sailed with the Argonauts to find the golden fleece","Athena turned him into a woman, and then years later back into a man","Revealed to Oedipus that Oedipus had married his own mother"]', 1, 'Sailed with the Argonauts to find the golden fleece is the correct answer.'),
    ('Mythology', 'easy', 'Who was the King of Gods in Ancient Greek mythology?', '["Hermes","Zeus","Poseidon","Apollo"]', 1, 'Zeus is the correct answer.'),
    ('Mythology', 'easy', 'The greek god Poseidon was the god of what?', '["War","Fire","Sun","The Sea"]', 3, 'The Sea is the correct answer.'),
    ('Mythology', 'easy', 'In most traditions, who was the wife of Zeus?', '["Athena","Aphrodite","Hera","Hestia"]', 2, 'Hera is the correct answer.'),
    ('Mythology', 'easy', 'What mytological creatures have women''s faces and vultures'' bodies?', '["Mermaids","Nymph","Harpies","Lilith"]', 2, 'Harpies is the correct answer.'),
    ('Mythology', 'easy', 'The Nike apparel and footwear brand takes it''s name from the Greek goddess of what?', '["Honor","Strength","Courage","Victory"]', 3, 'Victory is the correct answer.')
) AS v(topic, difficulty, question_text, options, correct_answer_index, explanation)
WHERE NOT EXISTS (
    SELECT 1 FROM public.questions q WHERE lower(q.question_text) = lower(v.question_text)
);

INSERT INTO public.questions (topic, difficulty, question_text, options, correct_answer_index, explanation)
SELECT v.topic, v.difficulty::public.difficulty_level, v.question_text, v.options::jsonb, v.correct_answer_index, v.explanation
FROM (VALUES
    ('Mythology', 'medium', 'Which multi-headed serpent of Lerna grew two new heads whenever one was severed unless cauterized by fire?', '["Chimera","Cerberus","Lernaean Hydra","Typhon"]', 2, 'Heracles defeated the Lernaean Hydra with help from his nephew Iolaus wielding firebrands.'),
    ('Mythology', 'medium', 'In Norse cosmology, what colossal evergreen ash tree connects all Nine Realms?', '["Yggdrasil","Valhalla","Bifrost","Asgard"]', 0, 'Yggdrasil’s branches shade Asgard while its three roots reach deep across the cosmos.'),
    ('Mythology', 'medium', 'Who was the ingenious Greek inventor who designed the Cretan Labyrinth before crafting wax-bound wings?', '["Hephaestus","Icarus","Prometheus","Daedalus"]', 3, 'Daedalus built wings for himself and his son Icarus to escape King Minos’s island.'),
    ('Mythology', 'medium', 'In Egyptian afterlife judgment, a deceased soul’s heart is weighed against the ostrich feather of which goddess of truth?', '["Isis","Ma''at","Bastet","Hathor"]', 1, 'Only a heart lighter than or equal to Ma''at''s feather could enter the Field of Reeds.'),
    ('Mythology', 'medium', 'Which Greek Titan defied Zeus by stealing celestial fire for mortals and was chained to a cliff?', '["Atlas","Cronus","Prometheus","Hyperion"]', 2, 'Prometheus carried sparks of fire hidden inside a hollow giant fennel stalk.'),
    ('Mythology', 'medium', 'What is the name of Odin''s miraculous eight-legged horse in Norse mythology?', '["Sleipnir","Gullfaxi","Grani","Svadilfari"]', 0, 'Sleipnir could gallop swiftly across land, sea, and even the air.'),
    ('Mythology', 'medium', 'What sacred treasure did Jason and the Argonauts sail aboard the Argo to retrieve from distant Colchis?', '["The Golden Apple","The Golden Fleece","The Ambrosia Cup","The Aegis Shield"]', 1, 'Guarded by a sleepless dragon, the Golden Fleece was won with Medea''s aid.'),
    ('Mythology', 'medium', 'In Greek myth, which harvest goddess brought winter to the world whenever her daughter Persephone returned to Hades?', '["Hestia","Demeter","Selene","Eos"]', 1, 'Demeter allowed crops to bloom again each spring when Persephone ascended to Olympus.'),
    ('Mythology', 'medium', 'In Hindu tradition, which elephant-headed god is revered as the remover of obstacles and patron of new beginnings?', '["Hanuman","Kartikeya","Ganesha","Indra"]', 2, 'Devotees traditionally invoke Ganesha at the start of ceremonies, journeys, and writings.'),
    ('Mythology', 'medium', 'Which dwarven-forged spear carried by Odin never missed its target in Norse mythology?', '["Mjolnir","Gram","Gungnir","Tyrfing"]', 2, 'The sons of Ivaldi crafted Gungnir, inscribed with sacred runes on its tip.'),
    ('Mythology', 'medium', 'In Homer''s Trojan War cycle, which Greek champion was nearly invulnerable except for the heel held by his mother Thetis?', '["Hector","Odysseus","Patroclus","Achilles"]', 3, 'Paris eventually felled Achilles with an arrow guided by Apollo.'),
    ('Mythology', 'medium', 'Who was the famous blind prophet of Thebes who delivered grim truths in both Oedipus Rex and The Odyssey?', '["Tiresias","Cassandra","Orpheus","Laocoon"]', 0, 'Odysseus consulted Tiresias''s shade in the Underworld to learn his route home to Ithaca.'),
    ('Mythology', 'medium', 'In Mesoamerican and Aztec myth, what deity''s name translates to ''Feathered Serpent''?', '["Huitzilopochtli","Tezcatlipoca","Quetzalcoatl","Tlaloc"]', 2, 'Quetzalcoatl was patron of winds, dawn, arts, and priestly learning.'),
    ('Mythology', 'medium', 'In Norse mythology, which immense sea serpent circles the oceans of Midgard grasping its own tail?', '["Nidhogg","Jormungandr","Garmr","Lyngbakr"]', 1, 'Thor and the World Serpent Jormungandr are fated to slay one another at Ragnarok.'),
    ('Mythology', 'medium', 'Which Greek poet-musician descended to the Underworld and charmed Hades with his lyre to win back Eurydice?', '["Orpheus","Pan","Linus","Narcissus"]', 0, 'Orpheus lost Eurydice at the exit because he turned around one step too soon.'),
    ('Mythology', 'medium', 'In Egyptian mythology, which falcon-headed sky god battled his uncle Set to reclaim the throne of Egypt?', '["Thoth","Khonsu","Osiris","Horus"]', 3, 'Living Egyptian pharaohs were closely identified as earthly manifestations of Horus.'),
    ('Mythology', 'medium', 'In Norse myth, what great golden-shield-roofed hall inside Asgard welcomes warriors chosen by the Valkyries?', '["Folkwang","Helheim","Valhalla","Muspelheim"]', 2, 'Its rafters were built of spears and its 540 wide doors welcomed fallen heroes.'),
    ('Mythology', 'medium', 'In Greek mythology, Persephone must return to the underworld because she had eaten what kind of seeds?', '["Orange","Fig","Sunflower","Pomegranate"]', 3, 'Pomegranate is the correct answer.'),
    ('Mythology', 'medium', 'Which of these Roman gods doesn''t have a counterpart in Greek mythology?', '["Vulcan","Janus","Mars","Juno"]', 1, 'Janus is the correct answer.'),
    ('Mythology', 'medium', 'Who is the father of Icarus, who flew too close to the sun?', '["Perseus","Minos","Zeus","Daedalus"]', 3, 'Daedalus is the correct answer.'),
    ('Mythology', 'medium', 'In African mythology, Anansi is a trickster and storyteller who takes the shape of which animal?', '["Spider","Crocodile","Wild dog","Monkey"]', 0, 'Spider is the correct answer.'),
    ('Mythology', 'medium', 'According to the Egyptian Myth of Osiris, who murdered Osiris?', '["Ra","Horus","Anhur","Set"]', 3, 'Set is the correct answer.'),
    ('Mythology', 'medium', 'What animal did Queen Pasipahe sleep with before she gave birth to the Minotaur in Greek Mythology?', '["Pig","Horse","Bull","Ox"]', 2, 'Bull is the correct answer.'),
    ('Mythology', 'medium', 'Hera is god of...', '["Sea","Agriculture","War","Marriage"]', 3, 'Marriage is the correct answer.'),
    ('Mythology', 'medium', 'Who is the God Loki''s son?', '["Fenrir","Sigyn","Hel","Odin"]', 0, 'Fenrir is the correct answer.'),
    ('Mythology', 'medium', 'Which greek god/goddess tossed a golden apple with the words "for the fairest" into the middle of the feast of the gods?', '["Artemis","Hades","Ares","Eris"]', 3, 'Eris is the correct answer.'),
    ('Mythology', 'medium', 'Which of the following Mesopotamian mythological figures was NOT a deity?', '["Enki","Enkimdu","Enlil","Enkidu"]', 3, 'Enkidu is the correct answer.'),
    ('Mythology', 'medium', 'This Greek mythological figure is the god/goddess of battle strategy (among other things).', '["Artemis","Athena","Ares","Apollo"]', 1, 'Athena is the correct answer.'),
    ('Mythology', 'medium', 'What is the name of the first human being in Norse mythology?', '["Asger","Ask","Ake","Asmund"]', 1, 'Ask is the correct answer.'),
    ('Mythology', 'medium', 'Hel was the daughter of which Norse Mythological figure?', '["Thor","Odin","Balder","Loki"]', 3, 'Loki is the correct answer.')
) AS v(topic, difficulty, question_text, options, correct_answer_index, explanation)
WHERE NOT EXISTS (
    SELECT 1 FROM public.questions q WHERE lower(q.question_text) = lower(v.question_text)
);

INSERT INTO public.questions (topic, difficulty, question_text, options, correct_answer_index, explanation)
SELECT v.topic, v.difficulty::public.difficulty_level, v.question_text, v.options::jsonb, v.correct_answer_index, v.explanation
FROM (VALUES
    ('Mythology', 'hard', 'In Norse prophecy, which monstrous wolf—child of Loki—breaks free at Ragnarok and slays Odin?', '["Jormungandr","Fenrir","Sleipnir","Nidhogg"]', 1, 'The Aesir bound Fenrir with the magical ribbon Gleipnir until the twilight of the gods.'),
    ('Mythology', 'hard', 'Which ancient Mesopotamian epic from Uruk preserves one of the world’s earliest flood myths?', '["Enuma Elish","Theogony","Epic of Gilgamesh","Metamorphoses"]', 2, 'On Tablet XI of the Epic of Gilgamesh, Utnapishtim recounts surviving the great deluge.'),
    ('Mythology', 'hard', 'In Shinto tradition, which sun goddess retreated into the cave Ama-no-Iwato, plunging the world into darkness?', '["Amaterasu","Izanami","Tsukuyomi","Inari"]', 0, 'The other kami coaxed Amaterasu back out using a sacred mirror and jewel.'),
    ('Mythology', 'hard', 'Who is the Greek Underworld ferryman who guides souls across the rivers Styx and Acheron for a coin?', '["Thanatos","Hypnos","Minos","Charon"]', 3, 'Ancient Greeks placed a small coin called an obol in burials as payment for Charon.'),
    ('Mythology', 'hard', 'In Irish Ulster Cycle legend, which warrior wielded the barbed spear Gae Bulg and earned the name "Hound of Culann"?', '["Cú Chulainn","Fionn mac Cumhaill","Lugh","Manannán"]', 0, 'Born Sétanta, Cú Chulainn gained his famous name as a boy defending Culann’s smithy.'),
    ('Mythology', 'hard', 'In Norse myth, which vigilant Asgard guardian possesses keen sight and blows the Gjallarhorn to signal Ragnarok?', '["Vidar","Tyr","Heimdall","Bragi"]', 2, 'Heimdall could reportedly hear grass growing on Earth and wool growing on sheep.'),
    ('Mythology', 'hard', 'Which daughter of Trojan King Priam spoke true prophecies yet was cursed by Apollo so no one would ever believe her?', '["Andromache","Helen","Cassandra","Hecuba"]', 2, 'Cassandra warned Troy in vain not to bring the wooden horse within its gates.'),
    ('Mythology', 'hard', 'In ancient Egyptian religion, which ibis-headed deity presided over writing, wisdom, lunar cycles, and cosmic reckoning?', '["Thoth","Sobek","Ptah","Khepri"]', 0, 'Thoth recorded the verdict when hearts were weighed in the Hall of Ma''at.'),
    ('Mythology', 'hard', 'Which dragon or serpent in Norse cosmology gnaws relentlessly at the deepest root of Yggdrasil in Niflheim?', '["Nidhogg","Surtur","Fafnir","Hraesvelgr"]', 0, 'The squirrel Ratatoskr scurries up and down Yggdrasil trading insults between the eagle and Nidhogg.'),
    ('Mythology', 'hard', 'Which cunning King of Corinth was condemned in Tartarus to push a massive boulder uphill for all eternity?', '["Tantalus","Sisyphus","Ixion","Tityos"]', 1, 'Sisyphus temporarily cheated death by binding Thanatos in his own chains.'),
    ('Mythology', 'hard', 'Which Phoenician princess was carried across the sea by Zeus disguised as a gentle white bull, lending her name to a continent?', '["Io","Leda","Europa","Semele"]', 2, 'Europa''s brother Cadmus went searching for her and later founded Thebes.'),
    ('Mythology', 'hard', 'Which courageous Norse god placed his right hand inside Fenrir''s jaws as a pledge so the wolf would accept the ribbon Gleipnir?', '["Hodr","Freyr","Tyr","Ullr"]', 2, 'Tyr lost his hand cleanly at the wolf-joint when Fenrir realized the chain could not be broken.'),
    ('Mythology', 'hard', 'In Greek myth, what trio of goddesses—Clotho, Lachesis, and Atropos—spun, measured, and snipped the thread of mortal destiny?', '["The Graces","The Muses","The Moirai (Fates)","The Erinyes (Furies)"]', 2, 'Not even the Olympian gods usually overrode the measured allotments of the Moirai.'),
    ('Mythology', 'hard', 'In Finland''s national epic the Kalevala, who is the ancient shaman-bard possessing magical songs who crafted the Sampo alongside Ilmarinen?', '["Lemminkainen","Joukahainen","Vainamoinen","Kullervo"]', 2, 'Vainamoinen crafted a kantele harp from the jawbone of a gigantic pike.'),
    ('Mythology', 'hard', 'Which Mesopotamian goddess of love and war famously descended past seven gates into the underworld ruled by her sister Ereshkigal?', '["Tiamat","Ishtar","Ninhursag","Lamashtu"]', 1, 'Known in Sumerian as Inanna and Akkadian as Ishtar, she had to surrender an emblem at each gate.'),
    ('Mythology', 'hard', 'In Arthurian legend, what misty island served both as the forge of Excalibur and the resting place to which Arthur was ferried?', '["Tintagel","Lyonesse","Avalon","Camelot"]', 2, 'Geoffrey of Monmouth first named Insula Avallonis as the Isle of Apples.'),
    ('Mythology', 'hard', 'Which legendary Polynesian culture hero snared the sun to lengthen the day and hauled up New Zealand''s North Island with a magical jawbone hook?', '["Tangaroa","Maui","Rangi","Tane"]', 1, 'Known across Maori, Hawaiian, and Samoan stories, Maui also stole fire from Mahuika.'),
    ('Mythology', 'hard', 'In Greek tragedy and myth, outside which Greek city did the winged Sphinx pose her famous riddle to passing travelers?', '["Sparta","Corinth","Thebes","Argos"]', 2, 'Oedipus solved her riddle (''humankind''), saving Thebes and claiming the throne.'),
    ('Mythology', 'hard', 'In West African Yoruba cosmology, which trickster Orisha guards crossroads and translates messages between mortals and deities?', '["Ogun","Shango","Eshu","Obatala"]', 2, 'Eshu (also known as Elegba) wears two-toned attire symbolizing perspective and choice.'),
    ('Mythology', 'hard', 'Which twin archer deities were born to Zeus and Leto on the floating Aegean island of Delos?', '["Ares and Athena","Apollo and Artemis","Hermes and Hestia","Hephaestus and Aphrodite"]', 1, 'Artemis aided her mother Leto shortly after her own birth in bringing forth Apollo.'),
    ('Mythology', 'hard', 'In Norse prophecy, what monstrous blood-stained hound breaks loose from Gnipahellir cave to fight Tyr at Ragnarok?', '["Orthrus","Garmr","Skoll","Hati"]', 1, 'Garmr and Tyr ultimately slay one another during the final battle.'),
    ('Mythology', 'hard', 'In Hindu epic lore, who is the golden eagle-winged king of birds serving as the swift mount (vahana) of Vishnu?', '["Airavata","Garuda","Nandi","Jatayu"]', 1, 'Garuda later inspired the national emblem of both Thailand and Indonesia.'),
    ('Mythology', 'hard', 'Which Phrygian king in Greek myth begged Dionysus to undo his ''Golden Touch'' by washing his hands in the River Pactolus?', '["Croesus","Midas","Pelops","Agamemnon"]', 1, 'Gold flakes washed into the Pactolus sand are humorously linked to King Midas''s cure.'),
    ('Mythology', 'hard', 'In Slavic folklore, what formidable forest witch flies in a mortar and dwells in a spinning hut perched on giant chicken legs?', '["Rusalka","Kikimora","Baba Yaga","Vodyanoy"]', 2, 'Baba Yaga tests heroes like Vasilisa the Beautiful before granting wisdom or doom.'),
    ('Mythology', 'hard', 'Which colossal serpent-bodied ''Father of All Monsters'' battled Zeus for cosmic supremacy until pinned beneath Mount Etna?', '["Typhon","Enceladus","Echidna","Python"]', 0, 'Alongside his mate Echidna, Typhon sired Orthrus, Cerberus, and the Lernaean Hydra.'),
    ('Mythology', 'hard', 'Who did Hippomenes defeat in a footrace?', '["Theseus","Jason","Atalanta","Peleus"]', 2, 'Atalanta is the correct answer.'),
    ('Mythology', 'hard', 'Who is a minor god that is protector and creator of various arts, such as cheese making and bee keeping.', '["Autonoe","Cephisso","Carme","Aristaeus"]', 3, 'Aristaeus is the correct answer.'),
    ('Mythology', 'hard', 'Nidhogg is a mythical creature from what mythology?', '["Greek","Norse","Hindu","Egyptian"]', 1, 'Norse is the correct answer.'),
    ('Mythology', 'hard', 'Talos, the mythical giant bronze man, was the protector of which island?', '["Sicily","Crete","Cyprus","Sardinia"]', 1, 'Crete is the correct answer.'),
    ('Mythology', 'hard', 'In Norse mythology, what is the name of the serpent which eats the roots of the ash tree Yggdrasil?', '["Ymir","Nidhogg","Bragi","Odin"]', 1, 'Nidhogg is the correct answer.')
) AS v(topic, difficulty, question_text, options, correct_answer_index, explanation)
WHERE NOT EXISTS (
    SELECT 1 FROM public.questions q WHERE lower(q.question_text) = lower(v.question_text)
);

INSERT INTO public.questions (topic, difficulty, question_text, options, correct_answer_index, explanation)
SELECT v.topic, v.difficulty::public.difficulty_level, v.question_text, v.options::jsonb, v.correct_answer_index, v.explanation
FROM (VALUES
    ('Geography', 'easy', 'Which is the largest ocean on Earth by surface area and water volume?', '["Atlantic Ocean","Indian Ocean","Pacific Ocean","Arctic Ocean"]', 2, 'The Pacific Ocean covers nearly a third of Earth’s entire surface.'),
    ('Geography', 'easy', 'What is the official national capital city of Australia?', '["Sydney","Canberra","Melbourne","Perth"]', 1, 'Canberra was purpose-built inland in 1913 as a compromise between Sydney and Melbourne.'),
    ('Geography', 'easy', 'Which South American country contains roughly 60 percent of the Amazon rainforest?', '["Brazil","Colombia","Peru","Bolivia"]', 0, 'The majority of the Amazon Basin lies within northern and western Brazil.'),
    ('Geography', 'easy', 'Which European capital stands astride the River Thames and features Tower Bridge?', '["Dublin","Paris","Amsterdam","London"]', 3, 'London was founded by the Romans as Londinium along the tidal River Thames.'),
    ('Geography', 'easy', 'On which continent does the vast Sahara Desert stretch from the Atlantic Ocean to the Red Sea?', '["Asia","Africa","Australia","South America"]', 1, 'Covering over 9 million square kilometers, the Sahara spans North Africa.'),
    ('Geography', 'easy', 'All of the following are classified as Finno-Ugric languages EXCEPT:', '["Estonian","Finnish","Samoyedic","Hungarian"]', 2, 'Samoyedic is the correct answer.'),
    ('Geography', 'easy', 'What state is the largest state of the United States of America?', '["Alaska","California","Texas","Washington"]', 0, 'Alaska is the correct answer.'),
    ('Geography', 'easy', 'What is Canada''s smallest province?', '["Yukon","Prince Edward Island","Nova Scotia","New Brunswick"]', 1, 'Prince Edward Island is the correct answer.'),
    ('Geography', 'easy', 'Which US state is also known as the "Lone Star State"?', '["Tennessee","Alabama","Texas","Kentucky"]', 2, 'Texas is the correct answer.'),
    ('Geography', 'easy', 'Which of the following Japanese islands is the biggest?', '["Hokkaido","Shikoku","Honshu","Kyushu"]', 2, 'Honshu is the correct answer.'),
    ('Geography', 'easy', 'If soccer is called football in England, what is American football called in England?', '["Handball","Touchdown","Combball","American football"]', 3, 'American football is the correct answer.'),
    ('Geography', 'easy', 'Which US state is furthest north east?', '["Maine","Georgia","Florida","New York"]', 0, 'Maine is the correct answer.'),
    ('Geography', 'easy', 'What is the capital of Romania?', '["Belgrade","Bucharest","Bratislava","Budapest"]', 1, 'Bucharest is the correct answer.'),
    ('Geography', 'easy', 'What is the capital of Denmark?', '["Copenhagen","Aalborg","Aarhus","Odense"]', 0, 'Copenhagen is the correct answer.'),
    ('Geography', 'easy', 'What country has a horizontal bicolor red and white flag?', '["Liechenstein","Malta","Monaco","Bahrain"]', 2, 'Monaco is the correct answer.'),
    ('Geography', 'easy', 'About how many countries are there in the world?', '["500","200","300","100"]', 1, '200 is the correct answer.'),
    ('Geography', 'easy', 'Which of the following former Yugoslavian states is landlocked?', '["Croatia","Serbia","Bosnia and Herzegovina","Montenegro"]', 1, 'Serbia is the correct answer.'),
    ('Geography', 'easy', 'Which small country is located between the borders of France and Spain?', '["Vatican City","Lichtenstein","San Marino","Andorra"]', 3, 'Andorra is the correct answer.'),
    ('Geography', 'easy', 'What is the official language in Liechtenstein?', '["Italian","English","French","German"]', 3, 'German is the correct answer.'),
    ('Geography', 'easy', 'How many US states start with the letter K?', '["Two","Three","One","None"]', 0, 'Two is the correct answer.'),
    ('Geography', 'easy', 'Which country does Austria not border?', '["Slovenia","France","Switzerland","Slovakia"]', 1, 'France is the correct answer.'),
    ('Geography', 'easy', 'What is the capital of Finland?', '["Oslo","Helsinki","Macedonia","Jabraltar"]', 1, 'Helsinki is the correct answer.'),
    ('Geography', 'easy', 'How many time zones does China have?', '["1","2","3","4"]', 0, '1 is the correct answer.'),
    ('Geography', 'easy', 'What is the capital of Jamaica?', '["San Juan","Kingston","Port-au-Prince","Bridgetown"]', 1, 'Kingston is the correct answer.'),
    ('Geography', 'easy', 'Which Russian oblast forms a border with Poland?', '["Omsk","Nizhny Novgorod","Samara","Kaliningrad"]', 3, 'Kaliningrad is the correct answer.'),
    ('Geography', 'easy', 'How many stars are featured on New Zealand''s flag?', '["2","0","4","5"]', 2, '4 is the correct answer.'),
    ('Geography', 'easy', 'Vatican City, the smallest country in the world, is fully enclosed by which country?', '["France","Germany","Spain","Italy"]', 3, 'Italy is the correct answer.'),
    ('Geography', 'easy', 'What is the largest hot desert in the world?', '["Mojave","Gobi","Kalahari","Sahara"]', 3, 'Sahara is the correct answer.'),
    ('Geography', 'easy', 'The longest shared border in the world can be found between which two nations?', '["India and Pakistan","Russia and China","Chile and Argentina","Canada and the United States"]', 3, 'Canada and the United States is the correct answer.'),
    ('Geography', 'easy', 'Which of the following Arab countries does NOT have a flag containing only Pan-Arab colours?', '["Kuwait","United Arab Emirates","Qatar","Jordan"]', 2, 'Qatar is the correct answer.')
) AS v(topic, difficulty, question_text, options, correct_answer_index, explanation)
WHERE NOT EXISTS (
    SELECT 1 FROM public.questions q WHERE lower(q.question_text) = lower(v.question_text)
);

INSERT INTO public.questions (topic, difficulty, question_text, options, correct_answer_index, explanation)
SELECT v.topic, v.difficulty::public.difficulty_level, v.question_text, v.options::jsonb, v.correct_answer_index, v.explanation
FROM (VALUES
    ('Geography', 'medium', 'Which narrow waterway separates southern Spain in Europe from northern Morocco in Africa?', '["Strait of Hormuz","Bering Strait","Strait of Gibraltar","Strait of Malacca"]', 2, 'At its narrowest point, the Strait of Gibraltar spans only about 14 kilometers.'),
    ('Geography', 'medium', 'Which country has the longest total marine coastline in the world?', '["Canada","Russia","Indonesia","Australia"]', 0, 'Canada’s Arctic archipelago and rugged inlets yield over 202,000 kilometers of coastline.'),
    ('Geography', 'medium', 'Which nation flies the only national flag in the world that is neither a rectangle nor a square?', '["Bhutan","Switzerland","Vatican City","Nepal"]', 3, 'Nepal’s crimson flag is formed from two stacked triangular pennants.'),
    ('Geography', 'medium', 'Which major African river flows northward across Sudan and Egypt to empty into the Mediterranean Sea?', '["Congo River","Nile River","Zambezi River","Niger River"]', 1, 'The White Nile and Blue Nile converge at Khartoum before flowing north through Egypt.'),
    ('Geography', 'medium', 'Which mountain range forms the natural border between France and Spain?', '["Alps","Carpathians","Pyrenees","Apennines"]', 2, 'The Pyrenees stretch from the Bay of Biscay to the Mediterranean and shelter Andorra.'),
    ('Geography', 'medium', 'What is the capital of Senegal?', '["Nouakchott","Conakry","Monrovia","Dakar"]', 3, 'Dakar is the correct answer.'),
    ('Geography', 'medium', 'Where is the area commonly known as the Bermuda Triangle?', '["In the Caribbean Sea","North Atlantic Ocean, between Florida and Puerto Rico","North Pacific Ocean, between Japan and the USA","South Pacific Ocean, far off Chile"]', 1, 'North Atlantic Ocean, between Florida and Puerto Rico is the correct answer.'),
    ('Geography', 'medium', 'In the 2016 Global Peace Index poll, out of 163 countries, what was the United States of America ranked?', '["10","59","103","79"]', 2, '103 is the correct answer.'),
    ('Geography', 'medium', 'What is the highest mountain in the world?', '["Kangchenjunga","Mt. Everest","Mount Godwin Austen","Annapurna"]', 1, 'Mt. Everest is the correct answer.'),
    ('Geography', 'medium', 'Gibraltar, located just south of the Iberian peninsula, is a territory of which West Europe country?', '["France","Portugal","United Kingdom","Spain"]', 2, 'United Kingdom is the correct answer.'),
    ('Geography', 'medium', 'Which of the following countries is an island?', '["Cyprus","El Salvador","Azerbaijan","Djibouti"]', 0, 'Cyprus is the correct answer.'),
    ('Geography', 'medium', 'Where is the world''s oldest still operational space launch facility located?', '["Russia","Kazakhstan","Iran","United States"]', 1, 'Kazakhstan is the correct answer.'),
    ('Geography', 'medium', 'The White Cliffs of Dover is located in which country?', '["United States","Netherlands","United Kingdom","Sweden"]', 2, 'United Kingdom is the correct answer.'),
    ('Geography', 'medium', 'Which Canadian province has Charlottetown as its capital?', '["Prince Edward Island","Ontario","Saskachewan","Northwest Terrirories"]', 0, 'Prince Edward Island is the correct answer.'),
    ('Geography', 'medium', 'Which of the following countries does NOT recognize Armenia as an independent country?', '["Azerbaijan","Iran","Pakistan","Turkey"]', 2, 'Pakistan is the correct answer.'),
    ('Geography', 'medium', 'Which of these is NOT a city in Saudi Arabia?', '["Riyadh","Mecca","Medina","Dubai"]', 3, 'Dubai is the correct answer.'),
    ('Geography', 'medium', 'Bridgetown is the capital of which island country in the Carribean?', '["Cuba","Jamaica‎","Dominica","Barbados"]', 3, 'Barbados is the correct answer.'),
    ('Geography', 'medium', 'What was the most populous city in the Americas in 2015?', '["Los Angeles","New York","Mexico City","São Paulo"]', 3, 'São Paulo is the correct answer.'),
    ('Geography', 'medium', 'Where is the Volga River?', '["India","Sweden","Bulgaria","Russia"]', 3, 'Russia is the correct answer.'),
    ('Geography', 'medium', 'What Texas city is nicknamed "The Yellow Rose of Texas"?', '["Amarillo","Corpus Christi","Houston","Frisco"]', 0, 'Amarillo is the correct answer.'),
    ('Geography', 'medium', 'What is the capital of Estonia?', '["Tartu","Riga","Helsinki","Tallinn"]', 3, 'Tallinn is the correct answer.'),
    ('Geography', 'medium', 'Bikini Atoll is in which country?', '["Bahamas","Christmas Islands","Fiji","Marshall Islands"]', 3, 'Marshall Islands is the correct answer.'),
    ('Geography', 'medium', 'Which German city is located on the River Isar?', '["Munich","Dortmund","Berlin","Hamburg"]', 0, 'Munich is the correct answer.'),
    ('Geography', 'medium', 'The Japanese district Akihabara is also known by what nickname?', '["Electric Town","Big Eyes","Moon Walk River","Otaku Central"]', 0, 'Electric Town is the correct answer.'),
    ('Geography', 'medium', 'What is the official language of Bhutan?', '["Groma","Karen","Ladakhi","Dzongkha"]', 3, 'Dzongkha is the correct answer.'),
    ('Geography', 'medium', 'The formerly East-Prussian city of Königsberg is known as which Russian City today?', '["Krasnodar","Kaliningrad","Kazan","Kursk"]', 1, 'Kaliningrad is the correct answer.'),
    ('Geography', 'medium', 'The following Spanish provinces are located in the northern area of Spain except:', '["Navarre","León","Asturias","Murcia"]', 3, 'Murcia is the correct answer.'),
    ('Geography', 'medium', 'Frankenmuth, a US city nicknamed "Little Bavaria", is located in what state?', '["Pennsylvania","Michigan","Virginia","Kentucky"]', 1, 'Michigan is the correct answer.'),
    ('Geography', 'medium', 'What was the African nation of Zimbabwe formerly known as?', '["Zambia","Bulawayo","Rhodesia","Mozambique"]', 2, 'Rhodesia is the correct answer.'),
    ('Geography', 'medium', 'Which of these Japanese islands is the largest by area?', '["Iki","Okinawa","Shikoku","Odaiba"]', 2, 'Shikoku is the correct answer.')
) AS v(topic, difficulty, question_text, options, correct_answer_index, explanation)
WHERE NOT EXISTS (
    SELECT 1 FROM public.questions q WHERE lower(q.question_text) = lower(v.question_text)
);

INSERT INTO public.questions (topic, difficulty, question_text, options, correct_answer_index, explanation)
SELECT v.topic, v.difficulty::public.difficulty_level, v.question_text, v.options::jsonb, v.correct_answer_index, v.explanation
FROM (VALUES
    ('Geography', 'hard', 'Which landlocked Southern African kingdom is completely enclaved within South Africa?', '["Eswatini","Lesotho","Botswana","Malawi"]', 1, 'Lesotho shares 100% of its border with South Africa and sits entirely above 1,400 meters.'),
    ('Geography', 'hard', 'What is the deepest known oceanic trench on Earth, plunging to Challenger Deep in the western Pacific?', '["Tonga Trench","Java Trench","Mariana Trench","Puerto Rico Trench"]', 2, 'Challenger Deep in the Mariana Trench reaches nearly 11,000 meters beneath the surface.'),
    ('Geography', 'hard', 'Which East African Great Lake is the longest freshwater lake on Earth by length and second deepest overall?', '["Lake Victoria","Lake Malawi","Lake Turkana","Lake Tanganyika"]', 3, 'Lake Tanganyika stretches roughly 673 kilometers north-to-south in the Western Rift.'),
    ('Geography', 'hard', 'Which pair of South American countries are completely landlocked?', '["Bolivia and Paraguay","Uruguay and Bolivia","Ecuador and Paraguay","Peru and Bolivia"]', 0, 'Bolivia and Paraguay are the only two sovereign countries in the Americas without ocean coasts.'),
    ('Geography', 'hard', 'When counting overseas territories and departments, which country spans the greatest number of standard time zones (12)?', '["Russia","United States","France","United Kingdom"]', 2, 'From French Polynesia to Wallis and Futuna and Reunion, France crosses 12 time zones.'),
    ('Geography', 'hard', 'Which of these is an official currency of the Cook Islands?', '["New Zealand Dollar","United States Dollar","British Pound","Australian Dollar"]', 0, 'New Zealand Dollar is the correct answer.'),
    ('Geography', 'hard', 'Ouagadougou is the capital of which African country?', '["Central African Republic","Zambia","Senegal","Burkina Faso"]', 3, 'Burkina Faso is the correct answer.'),
    ('Geography', 'hard', 'Which of these countries is NOT the only country to start with that letter of the alphabet?', '["Zambia","Qatar","Yemen","Oman"]', 0, 'Zambia is the correct answer.'),
    ('Geography', 'hard', 'What is the world''s smallest country by population?', '["Nauru","Lichtenstein","Marshall Islands","Vatican City"]', 3, 'Vatican City is the correct answer.'),
    ('Geography', 'hard', 'What is the largest city and commercial capital of Sri Lanka?', '["Kandy","Negombo","Moratuwa","Colombo"]', 3, 'Colombo is the correct answer.'),
    ('Geography', 'hard', 'The prefix Sino- (As in Sino-American) is used to refer to what nationality?', '["Indian","Japanese","Chinese","Russian"]', 2, 'Chinese is the correct answer.'),
    ('Geography', 'hard', 'How many stations does the Central Line have on the London Underground?', '["47","43","49","51"]', 2, '49 is the correct answer.'),
    ('Geography', 'hard', 'Which is not a country in Africa?', '["Somalia","Senegal","Liberia","Guyana"]', 3, 'Guyana is the correct answer.'),
    ('Geography', 'hard', 'What is the capital of Wisconsin, USA?', '["Wisconsin Dells","Madison","Green Bay","Milwaukee"]', 1, 'Madison is the correct answer.'),
    ('Geography', 'hard', 'The mountainous Khyber Pass connects which of the two following countries?', '["Tajikistan and Kyrgyzstan","Pakistan and India","India and Nepal","Afghanistan and Pakistan"]', 3, 'Afghanistan and Pakistan is the correct answer.'),
    ('Geography', 'hard', 'In what part of Wales will you find the village Llanfairpwllgwyngyllgogerychwyrndrobwllllantysiliogogogoch?', '["Anglesey","Pembrokeshire","Wrexham","Bridgend"]', 0, 'Anglesey is the correct answer.'),
    ('Geography', 'hard', 'Which of these cities has a 4° East longitude.', '["Rio de Janero","Toronto","Amsterdam","Hong Kong"]', 2, 'Amsterdam is the correct answer.'),
    ('Geography', 'hard', 'Where is the city of Haarlem located?', '["The Netherlands","Switzerland","Germany","United States"]', 0, 'The Netherlands is the correct answer.'),
    ('Geography', 'hard', 'Where is Fort Marlborough located?', '["Dover","London","Bengkulu","Singapore"]', 2, 'Bengkulu is the correct answer.'),
    ('Geography', 'hard', 'The emblem on the flag of the Republic of Tajikistan features a sunrise over mountains below what symbol?', '["Crown","Tree","Sickle","Bird"]', 0, 'Crown is the correct answer.'),
    ('Geography', 'hard', 'What North American tourist attraction is served by the "Maid of the Mist" tour company?', '["Disney World","Niagara Falls","Whistler, British Columbia","Yosemite National Park"]', 1, 'Niagara Falls is the correct answer.'),
    ('Geography', 'hard', 'What is the most common climbing route for the second highest mountain in the world, K2?', '["Cesen Route","Magic Line","Abruzzi Spur","Polish Line"]', 2, 'Abruzzi Spur is the correct answer.'),
    ('Geography', 'hard', 'Which is the largest freshwater lake in the world?', '["Caspian Sea","Lake Huron","Lake Michigan","Lake Superior"]', 3, 'Lake Superior is the correct answer.'),
    ('Geography', 'hard', 'What is the name of the Canadian national anthem?', '["Leaf-Spangled Banner","O Canada","O Red Maple","March of the Puck Drop"]', 1, 'O Canada is the correct answer.'),
    ('Geography', 'hard', 'Which of these is NOT a real tectonic plate?', '["Eurasian Plate","Atlantic Plate","North American Plate","Nazca Plate"]', 1, 'Atlantic Plate is the correct answer.'),
    ('Geography', 'hard', 'Into which basin does the Jordan River flow into?', '["Dead Sea","Caspian Sea","Salton Sea","Aral Sea"]', 0, 'Dead Sea is the correct answer.'),
    ('Geography', 'hard', 'Which of these cities is NOT in England?', '["Southampton","Edinburgh","Oxford","Manchester"]', 1, 'Edinburgh is the correct answer.'),
    ('Geography', 'hard', 'Which country was NOT formerly part of Yugoslavia?', '["Macedonia","Croatia","Albania","Serbia"]', 2, 'Albania is the correct answer.'),
    ('Geography', 'hard', 'What is the area of Vatican City?', '["0.10km^2","0.44km^2","0.86km^2","12.00km^2"]', 1, '0.44km^2 is the correct answer.'),
    ('Geography', 'hard', 'Where is Timbuktu located?', '["Mali, Africa","Mauritania, Africa","Azerbaijan, Asia","Bangladesh, Asia"]', 0, 'Mali, Africa is the correct answer.')
) AS v(topic, difficulty, question_text, options, correct_answer_index, explanation)
WHERE NOT EXISTS (
    SELECT 1 FROM public.questions q WHERE lower(q.question_text) = lower(v.question_text)
);

INSERT INTO public.questions (topic, difficulty, question_text, options, correct_answer_index, explanation)
SELECT v.topic, v.difficulty::public.difficulty_level, v.question_text, v.options::jsonb, v.correct_answer_index, v.explanation
FROM (VALUES
    ('Tech & Computing', 'easy', 'What does the web prefix "HTTP" stand for?', '["High Tech Transfer Protocol","HyperText Transfer Protocol","Host Terminal Transport Path","Hyperlink Text Tracking Process"]', 1, 'HyperText Transfer Protocol defines how web browsers and servers exchange pages.'),
    ('Tech & Computing', 'easy', 'Who co-founded Microsoft alongside childhood friend Paul Allen in 1975?', '["Steve Jobs","Larry Ellison","Bill Gates","Tim Berners-Lee"]', 2, 'Bill Gates and Paul Allen launched Microsoft in Albuquerque, starting with Altair BASIC.'),
    ('Tech & Computing', 'easy', 'How many binary bits make up one single byte in standard computing?', '["8","4","16","32"]', 0, 'An 8-bit byte represents 256 possible values, from 0 to 255.'),
    ('Tech & Computing', 'easy', 'Which keyboard shortcut copies highlighted text to the clipboard on Windows and Linux?', '["Ctrl + V","Ctrl + X","Ctrl + Z","Ctrl + C"]', 3, 'Ctrl + C copies, Ctrl + X cuts, and Ctrl + V pastes selected content.'),
    ('Tech & Computing', 'easy', 'Which widely used programming language shares its name with a family of large snakes (and honors Monty Python)?', '["Cobra","Python","Viper","Boa"]', 1, 'Guido van Rossum named Python after the comedy troupe Monty Python''s Flying Circus.'),
    ('Tech & Computing', 'easy', 'What does the computer port acronym ''USB'' stand for?', '["Universal Serial Bus","Unified System Block","User Storage Bank","Ultra Speed Bridge"]', 0, 'Universal Serial Bus standardized cables and power delivery for computer peripherals in the late 1990s.'),
    ('Tech & Computing', 'easy', 'Which technology company develops the iPhone and macOS operating system?', '["Microsoft","Google","Apple","Samsung"]', 2, 'Apple introduced macOS (originally Mac OS X) in 2001 and the first iPhone in 2007.'),
    ('Tech & Computing', 'easy', 'Inside computer hardware, what do the letters ''RAM'' stand for?', '["Read Access Module","Random Access Memory","Rapid Allocation Machine","Remote Array Memory"]', 1, 'Random Access Memory provides fast volatile workspace storage for active programs.'),
    ('Tech & Computing', 'easy', 'In web browsing history, what does the prefix ''WWW'' stand for?', '["World Wide Web","Wireless Web Window","Wide Web Workstation","World Wire Way"]', 0, 'Tim Berners-Lee first released the WorldWideWeb application in late 1990.'),
    ('Tech & Computing', 'easy', 'Which company released the Chrome web browser in 2008?', '["Mozilla","Microsoft","Apple","Google"]', 3, 'Google Chrome launched using the V8 JavaScript engine for rapid web rendering.'),
    ('Tech & Computing', 'easy', 'Which top-left keyboard key is commonly pressed to dismiss a dialog box or leave fullscreen mode?', '["Tab","Esc","Shift","Alt"]', 1, 'Bob Bemer introduced the Escape (Esc) key in 1960 to switch modes in computing.'),
    ('Tech & Computing', 'easy', 'Which video-sharing website launched in February 2005 with the first upload titled ''Me at the zoo''?', '["Vimeo","YouTube","Twitch","Dailymotion"]', 1, 'YouTube co-founder Jawed Karim uploaded the 19-second zoo clip in April 2005.'),
    ('Tech & Computing', 'easy', 'Which widely used lossy digital photo format takes its name from the Joint Photographic Experts Group?', '["PNG","GIF","SVG","JPG"]', 3, 'JPG (or JPEG) compresses photographs cleanly by discarding subtle visual detail.'),
    ('Tech & Computing', 'easy', 'Alongside red and green subpixels, which third primary color makes up standard RGB display pixels?', '["Yellow","Blue","Violet","Cyan"]', 1, 'Additive Red, Green, and Blue light combine across varying intensities to form millions of colors.'),
    ('Tech & Computing', 'easy', 'Which open-source operating system mascot is a cheerful penguin named Tux?', '["macOS","Windows","Linux","Solaris"]', 2, 'Larry Ewing illustrated Tux the penguin as the Linux mascot in 1996.'),
    ('Tech & Computing', 'easy', 'What does CPU stand for?', '["Central Processor Unit","Central Processing Unit","Central Process Unit","Computer Personal Unit"]', 1, 'Central Processing Unit is the correct answer.'),
    ('Tech & Computing', 'easy', 'HTML is what type of language?', '["Markup Language","Scripting Language","Macro Language","Programming Language"]', 0, 'Markup Language is the correct answer.'),
    ('Tech & Computing', 'easy', 'What is the code name for the mobile operating system Android 7.0?', '["Ice Cream Sandwich","Jelly Bean","Marshmallow","Nougat"]', 3, 'Nougat is the correct answer.'),
    ('Tech & Computing', 'easy', 'What is the most preferred image format used for logos in the Wikimedia database?', '[".png",".svg",".jpeg",".gif"]', 1, '.svg is the correct answer.'),
    ('Tech & Computing', 'easy', 'What is the commonly used keyboard shortcut for the ''Copy'' function on Windows OS?', '["Ctrl + C","Ctrl + X","Alt + X","Alt + C"]', 0, 'Ctrl + C is the correct answer.'),
    ('Tech & Computing', 'easy', 'What does the "MP" stand for in MP3?', '["Moving Picture","Music Player","Micro Point","Multi Pass"]', 0, 'Moving Picture is the correct answer.'),
    ('Tech & Computing', 'easy', 'What does the term USB stand for?', '["Universal Simtex Blot","Unified Signal Bus","Universal Serial Bus","Unityped Semtex Backer"]', 2, 'Universal Serial Bus is the correct answer.'),
    ('Tech & Computing', 'easy', 'The programming language ''Swift'' was created to replace what other programming language?', '["Objective-C","Ruby","C++","C#"]', 0, 'Objective-C is the correct answer.'),
    ('Tech & Computing', 'easy', 'What does SSD stand for?', '["Source Solution Drive","Solid State Drive","Solution Source Disk","Solid State Disk"]', 1, 'Solid State Drive is the correct answer.'),
    ('Tech & Computing', 'easy', 'The Windows OS was delevoped by which company?', '["Nokia","IBM","Microsoft","Apple"]', 2, 'Microsoft is the correct answer.'),
    ('Tech & Computing', 'easy', 'In computing, what does MIDI stand for?', '["Musical Interface of Digital Instruments","Musical Instrument Data Interface","Musical Instrument Digital Interface","Modular Interface of Digital Instruments"]', 2, 'Musical Instrument Digital Interface is the correct answer.'),
    ('Tech & Computing', 'easy', 'In "Hexadecimal", what color would be displayed from the color code? "#00FF00"?', '["Blue","Green","Red","Yellow"]', 1, 'Green is the correct answer.'),
    ('Tech & Computing', 'easy', 'The Electron computer was released in Britain during 1983 for the home computing market, by which company?', '["Amstrad PLC","Acorn Computers","Sinclair Research","Commodore Business Machines"]', 1, 'Acorn Computers is the correct answer.'),
    ('Tech & Computing', 'easy', 'What is the name of Layer 7 of the OSI model?', '["Application","Present","Network","Session"]', 0, 'Application is the correct answer.'),
    ('Tech & Computing', 'easy', 'The C programming language was created by this American computer scientist.', '["Dennis Ritchie","Tim Berners Lee","Willis Ware","al-Khwārizmī"]', 0, 'Dennis Ritchie is the correct answer.')
) AS v(topic, difficulty, question_text, options, correct_answer_index, explanation)
WHERE NOT EXISTS (
    SELECT 1 FROM public.questions q WHERE lower(q.question_text) = lower(v.question_text)
);

INSERT INTO public.questions (topic, difficulty, question_text, options, correct_answer_index, explanation)
SELECT v.topic, v.difficulty::public.difficulty_level, v.question_text, v.options::jsonb, v.correct_answer_index, v.explanation
FROM (VALUES
    ('Tech & Computing', 'medium', 'Inside a computer hardware system, what does the acronym "CPU" stand for?', '["Core Processing Utility","Central Power Unit","Central Processing Unit","Control Program Unit"]', 2, 'The Central Processing Unit fetches, decodes, and executes program instructions.'),
    ('Tech & Computing', 'medium', 'Who invented the World Wide Web in 1989 while working at CERN?', '["Tim Berners-Lee","Vint Cerf","Alan Turing","Linus Torvalds"]', 0, 'Tim Berners-Lee created HTML, HTTP, URLs, and the first web browser at CERN.'),
    ('Tech & Computing', 'medium', 'Which fundamental data structure retrieves elements in Last-In, First-Out (LIFO) order?', '["Queue","Hash Table","Linked List","Stack"]', 3, 'Just like a pile of plates, a Stack pushes and pops the top-most item first.'),
    ('Tech & Computing', 'medium', 'What default TCP port number is reserved for TLS-encrypted HTTPS web traffic?', '["80","443","22","8080"]', 1, 'Unencrypted HTTP uses port 80 by default, while encrypted HTTPS uses port 443.'),
    ('Tech & Computing', 'medium', 'Who released the first Linux operating system kernel in 1991 as a university student in Helsinki?', '["Richard Stallman","Ken Thompson","Linus Torvalds","Dennis Ritchie"]', 2, 'Linus Torvalds announced his hobby kernel project on Usenet newsgroup comp.os.minix.'),
    ('Tech & Computing', 'medium', 'What was the name given to Android 4.3?', '["Froyo","Jelly Bean","Nutella","Lollipop"]', 1, 'Jelly Bean is the correct answer.'),
    ('Tech & Computing', 'medium', 'In computing terms, typically what does CLI stand for?', '["Common Language Interface","Common Language Input","Command Line Interface","Control Line Interface"]', 2, 'Command Line Interface is the correct answer.'),
    ('Tech & Computing', 'medium', 'Which one of these is not an official development name for a Ubuntu release?', '["Mystic Mansion","Trusty Tahr","Utopic Unicorn","Wily Werewolf"]', 0, 'Mystic Mansion is the correct answer.'),
    ('Tech & Computing', 'medium', 'What is known as "the brain" of the Computer?', '["Motherboard","Graphics Processing Unit","Keyboard","Central Processing Unit"]', 3, 'Central Processing Unit is the correct answer.'),
    ('Tech & Computing', 'medium', 'Moore''s law originally stated that the number of transistors on a microprocessor chip would double every...', '["Year","Two Years","Eight Years","Four Years"]', 0, 'Year is the correct answer.'),
    ('Tech & Computing', 'medium', 'What was the name of the image that features as the default background wallpaper for Windows XP?', '["Azul","Bliss","Tulips","Red moon desert"]', 1, 'Bliss is the correct answer.'),
    ('Tech & Computing', 'medium', 'What five letter word is the motto of the IBM Computer company?', '["Think","Pixel","Logic","Click"]', 0, 'Think is the correct answer.'),
    ('Tech & Computing', 'medium', 'The computer OEM manufacturer Clevo, known for its Sager notebook line, is based in which country?', '["China (People''s Republic of)","Germany","Taiwan","United States"]', 2, 'Taiwan is the correct answer.'),
    ('Tech & Computing', 'medium', 'Originally used in PCM adapters, what frequency is the standard for sampling audio in the Compact Disc Digital Audio format?', '["1.5 MHz","44.1 kHz","32.0 kHz","20.5 kHz"]', 1, '44.1 kHz is the correct answer.'),
    ('Tech & Computing', 'medium', 'Which programming language was developed by Sun Microsystems in 1995?', '["Python","Solaris OS","Java","C++"]', 2, 'Java is the correct answer.'),
    ('Tech & Computing', 'medium', 'On which computer hardware device is the BIOS chip located?', '["Central Processing Unit","Graphics Processing Unit","Hard Disk Drive","Motherboard"]', 3, 'Motherboard is the correct answer.'),
    ('Tech & Computing', 'medium', 'What does AD stand for in relation to Windows Operating Systems?', '["Active Directory","Active Department","Automated Database","Alternative Drive"]', 0, 'Active Directory is the correct answer.'),
    ('Tech & Computing', 'medium', 'What was the first Android version specifically optimized for tablets?', '["Honeycomb","Froyo","Eclair","Marshmellow"]', 0, 'Honeycomb is the correct answer.'),
    ('Tech & Computing', 'medium', 'Whistler was the codename of this Microsoft Operating System.', '["Windows XP","Windows 7","Windows 2000","Windows 95"]', 0, 'Windows XP is the correct answer.'),
    ('Tech & Computing', 'medium', 'All of the following programs are classified as raster graphics editors EXCEPT:', '["Inkscape","GIMP","Paint.NET","Adobe Photoshop"]', 0, 'Inkscape is the correct answer.'),
    ('Tech & Computing', 'medium', 'What did the name of the Tor Anonymity Network orignially stand for?', '["The Onion Router","The Only Router","The Ominous Router","The Orange Router"]', 0, 'The Onion Router is the correct answer.'),
    ('Tech & Computing', 'medium', 'While Apple was formed in California, in which western state was Microsoft founded?', '["Washington","New Mexico","Colorado","Arizona"]', 1, 'New Mexico is the correct answer.'),
    ('Tech & Computing', 'medium', '.rs is the top-level domain for what country?', '["Romania","Rwanda","Serbia","Russia"]', 2, 'Serbia is the correct answer.'),
    ('Tech & Computing', 'medium', 'In programming, the ternary operator is mostly defined with what symbol(s)?', '["?:","?","??","if then"]', 0, '?: is the correct answer.'),
    ('Tech & Computing', 'medium', 'Generally, which component of a computer draws the most power?', '["Power Supply","Video Card","Processor","Hard Drive"]', 1, 'Video Card is the correct answer.'),
    ('Tech & Computing', 'medium', 'Which of these programming languages is a low-level language?', '["C#","Python","Assembly","Pascal"]', 2, 'Assembly is the correct answer.'),
    ('Tech & Computing', 'medium', 'What was Bitcoin''s block size limit in 2010?', '["1 TB","1GB","1 KB","1 MB"]', 3, '1 MB is the correct answer.'),
    ('Tech & Computing', 'medium', 'What does the DOS in Microsoft''s first operating system "MS-DOS" stand for?', '["Dumb Operating System","Diskless Operating System","Driver Oriented System","Disk Operating System"]', 3, 'Disk Operating System is the correct answer.'),
    ('Tech & Computing', 'medium', '.at is the top-level domain for what country?', '["Australia","Austria","Angola","Argentina"]', 1, 'Austria is the correct answer.'),
    ('Tech & Computing', 'medium', 'Laserjet and inkjet printers are both examples of what type of printer?', '["Daisywheel printer","Dot matrix printer","Non-impact printer","Impact printer"]', 2, 'Non-impact printer is the correct answer.')
) AS v(topic, difficulty, question_text, options, correct_answer_index, explanation)
WHERE NOT EXISTS (
    SELECT 1 FROM public.questions q WHERE lower(q.question_text) = lower(v.question_text)
);

INSERT INTO public.questions (topic, difficulty, question_text, options, correct_answer_index, explanation)
SELECT v.topic, v.difficulty::public.difficulty_level, v.question_text, v.options::jsonb, v.correct_answer_index, v.explanation
FROM (VALUES
    ('Tech & Computing', 'hard', 'What is the time complexity of searching for a key in a self-balancing binary search tree such as an AVL tree?', '["O(1)","O(log n)","O(n)","O(n log n)"]', 1, 'Rotations keep height logarithmic, guaranteeing O(log n) worst-case lookup.'),
    ('Tech & Computing', 'hard', 'In the 7-layer OSI networking model, which layer handles IP logical addressing and packet routing?', '["Data Link Layer","Transport Layer","Network Layer","Session Layer"]', 2, 'Layer 3 (Network Layer) routes packets across interconnected networks using IP addresses.'),
    ('Tech & Computing', 'hard', 'Which 19th-century mathematician wrote the first published algorithm meant for Charles Babbage''s Analytical Engine?', '["Ada Lovelace","Grace Hopper","Katherine Johnson","Emmy Noether"]', 0, 'Ada Lovelace detailed a step-by-step Bernoulli number computation in her 1843 Notes.'),
    ('Tech & Computing', 'hard', 'Which 1972 Bell Labs programming language created by Dennis Ritchie was used to rewrite the Unix kernel?', '["Pascal","Smalltalk","Fortran","C"]', 3, 'Dennis Ritchie developed C from earlier languages BCPL and B at Bell Labs.'),
    ('Tech & Computing', 'hard', 'In Git, which command creates a brand-new commit that undoes a past commit cleanly without altering commit history?', '["git reset --hard","git revert","git rebase","git cherry-pick"]', 1, 'Unlike git reset, git revert is safe on shared branches because it records an inverse commit.'),
    ('Tech & Computing', 'hard', 'In relational databases, which ACID property ensures committed transaction changes survive subsequent power loss or crashes?', '["Atomicity","Consistency","Isolation","Durability"]', 3, 'Durability typically relies on write-ahead logs flushed to non-volatile disk storage.'),
    ('Tech & Computing', 'hard', 'Who formalized an abstract symbol-manipulating computing machine in the landmark 1936 paper ''On Computable Numbers''?', '["Alonzo Church","John von Neumann","Alan Turing","Claude Shannon"]', 2, 'Alan Turing defined what became known as the universal Turing machine.'),
    ('Tech & Computing', 'hard', 'Which computer science pioneer built the first compiler and championed English-like programming languages that inspired COBOL?', '["Ada Lovelace","Grace Hopper","Margaret Hamilton","Barbara Liskov"]', 1, 'Rear Admiral Grace Hopper developed the A-0 compiler and FLOW-MATIC in the 1950s.'),
    ('Tech & Computing', 'hard', 'What cryptographic consensus mechanism described in Satoshi Nakamoto''s 2008 whitepaper secures Bitcoin blocks?', '["Proof of Stake","Proof of Authority","Proof of Work","Paxos"]', 2, 'Bitcoin miners perform Proof of Work using double SHA-256 hashing.'),
    ('Tech & Computing', 'hard', 'In Unix and Linux file permissions, what octal mode grants read, write, and execute to the owner and read plus execute to everyone else?', '["644","755","777","700"]', 1, 'Octal 7 represents rwx (4+2+1), while 5 represents r-x (4+0+1).'),
    ('Tech & Computing', 'hard', 'In TLS key exchange, what protocol enables two parties to establish a shared secret over a public channel?', '["HMAC","Diffie-Hellman","AES-GCM","CRC32"]', 1, 'Published in 1976 by Whitfield Diffie and Martin Hellman, it launched modern public-key cryptography.'),
    ('Tech & Computing', 'hard', 'Which British computer scientist invented the Quicksort algorithm in 1959 while sorting Russian words for machine translation?', '["Edsger Dijkstra","Donald Knuth","Tony Hoare","Robert Tarjan"]', 2, 'Sir Tony Hoare also created Hoare logic and Communicating Sequential Processes (CSP).'),
    ('Tech & Computing', 'hard', 'How many bits long is a standard IEEE 802 Ethernet MAC hardware address?', '["32 bits","48 bits","64 bits","128 bits"]', 1, 'A 48-bit MAC address is typically formatted as six colon-separated hexadecimal octets.'),
    ('Tech & Computing', 'hard', 'Which standard HTTP status code specifically indicates ''Too Many Requests'' for rate limiting?', '["403","409","422","429"]', 3, 'Defined in RFC 6585, status 429 pairs often with a Retry-After response header.'),
    ('Tech & Computing', 'hard', 'Which CPU cache level sits closest to the execution cores with the smallest capacity and lowest latency?', '["L3 Cache","L1 Cache","Virtual Swap","DRAM"]', 1, 'Level 1 cache is typically split into small instruction and data caches on each core.'),
    ('Tech & Computing', 'hard', 'In complexity theory, which class consists of decision problems whose ''yes'' solutions can be checked in polynomial time?', '["P","NP","PSPACE","EXP"]', 1, 'NP stands for Nondeterministic Polynomial time; whether P equals NP remains unsolved.'),
    ('Tech & Computing', 'hard', 'Which data structure underlies Git commits and file trees to identify content snapshots by cryptographic hash?', '["Bloom filter","Directed Acyclic Graph (DAG)","B+ tree","Skip list"]', 1, 'Each commit object points to parent commit hashes and a Merkle tree of snapshots.'),
    ('Tech & Computing', 'hard', 'Which NASA software engineering director popularized the term ''software engineering'' while leading Apollo flight software?', '["Katherine Johnson","Margaret Hamilton","Frances Allen","Radia Perlman"]', 1, 'Margaret Hamilton''s asynchronous priority scheduling helped save Apollo 11 from lunar-landing alarms.'),
    ('Tech & Computing', 'hard', 'In the C programming language, which unary operator retrieves the memory address of a variable?', '["*","&","->","::"]', 1, 'The address-of operator & yields a pointer, whereas * dereferences a pointer.'),
    ('Tech & Computing', 'hard', 'Which computer scientist designed the Spanning Tree Protocol (STP), preventing broadcast storms across bridged Ethernet networks?', '["Radia Perlman","Vint Cerf","Bob Metcalfe","Paul Baran"]', 0, 'Radia Perlman wrote the core Spanning Tree specification in just a few days at DEC.'),
    ('Tech & Computing', 'hard', 'Which standard HTTP request method is defined as idempotent and replaces the target resource completely with the supplied payload?', '["POST","PUT","PATCH","CONNECT"]', 1, 'Whereas POST creates resources non-idempotently and PATCH applies partial updates, PUT replaces the target state.'),
    ('Tech & Computing', 'hard', 'Along with NOR, which two-input digital logic gate is functionally complete and can build NOT, AND, and OR gates by itself?', '["XOR","NAND","XNOR","AND"]', 1, 'Early computers like the Apollo Guidance Computer were constructed predominantly using NOR and NAND logic gates.'),
    ('Tech & Computing', 'hard', 'CMOS is tech used for constructing integrated circuits. What does CMOS stand for?', '["Computer-made operating system","Complementary metal–oxide–semiconductor","Computer-made oscillating static","Complementary magnetic-ohms-semiconductor"]', 1, 'Complementary metal–oxide–semiconductor is the correct answer.'),
    ('Tech & Computing', 'hard', 'The internet domain .fm is the country-code top-level domain for which Pacific Ocean island nation?', '["Tuvalu","Marshall Islands","Fiji","Micronesia"]', 3, 'Micronesia is the correct answer.'),
    ('Tech & Computing', 'hard', 'Which kind of algorithm is Ron Rivest not famous for creating?', '["Hashing algorithm","Secret sharing scheme","Asymmetric encryption","Stream cipher"]', 1, 'Secret sharing scheme is the correct answer.'),
    ('Tech & Computing', 'hard', 'Dutch computer scientist Mark Overmars is known for creating which game development engine?', '["Construct","Torque 2D","Stencyl","Game Maker"]', 3, 'Game Maker is the correct answer.'),
    ('Tech & Computing', 'hard', 'According to DeMorgan''s Theorem, the Boolean expression (AB)'' is equivalent to:', '["AB'' + AB","A'' + B''","A''B + B''A","A''B''"]', 1, 'A'' + B'' is the correct answer.'),
    ('Tech & Computing', 'hard', 'Lenovo acquired IBM''s personal computer division, including the ThinkPad line of laptops and tablets, in what year?', '["1999","2008","2002","2005"]', 3, '2005 is the correct answer.'),
    ('Tech & Computing', 'hard', 'Which of these names was an actual codename for a cancelled Microsoft project?', '["Pollux","Neptune","Saturn","Enceladus"]', 1, 'Neptune is the correct answer.'),
    ('Tech & Computing', 'hard', 'America Online (AOL) started out as which of these online service providers?', '["Prodigy","GEnie","Quantum Link","CompuServe"]', 2, 'Quantum Link is the correct answer.')
) AS v(topic, difficulty, question_text, options, correct_answer_index, explanation)
WHERE NOT EXISTS (
    SELECT 1 FROM public.questions q WHERE lower(q.question_text) = lower(v.question_text)
);

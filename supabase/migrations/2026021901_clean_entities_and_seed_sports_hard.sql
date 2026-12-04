-- Clean residual HTML entities in existing seeded questions & add Sports/hard questions

UPDATE questions SET question_text = REPLACE(question_text, '&ouml;', 'ö'), explanation = REPLACE(COALESCE(explanation, ''), '&ouml;', 'ö'), options = REPLACE(options::text, '&ouml;', 'ö')::jsonb WHERE question_text LIKE '%&ouml;%' OR explanation LIKE '%&ouml;%' OR options::text LIKE '%&ouml;%';
UPDATE questions SET question_text = REPLACE(question_text, '&auml;', 'ä'), explanation = REPLACE(COALESCE(explanation, ''), '&auml;', 'ä'), options = REPLACE(options::text, '&auml;', 'ä')::jsonb WHERE question_text LIKE '%&auml;%' OR explanation LIKE '%&auml;%' OR options::text LIKE '%&auml;%';
UPDATE questions SET question_text = REPLACE(question_text, '&Aring;', 'Å'), explanation = REPLACE(COALESCE(explanation, ''), '&Aring;', 'Å'), options = REPLACE(options::text, '&Aring;', 'Å')::jsonb WHERE question_text LIKE '%&Aring;%' OR explanation LIKE '%&Aring;%' OR options::text LIKE '%&Aring;%';
UPDATE questions SET question_text = REPLACE(question_text, '&aring;', 'å'), explanation = REPLACE(COALESCE(explanation, ''), '&aring;', 'å'), options = REPLACE(options::text, '&aring;', 'å')::jsonb WHERE question_text LIKE '%&aring;%' OR explanation LIKE '%&aring;%' OR options::text LIKE '%&aring;%';
UPDATE questions SET question_text = REPLACE(question_text, '&nbsp;', ' '), explanation = REPLACE(COALESCE(explanation, ''), '&nbsp;', ' '), options = REPLACE(options::text, '&nbsp;', ' ')::jsonb WHERE question_text LIKE '%&nbsp;%' OR explanation LIKE '%&nbsp;%' OR options::text LIKE '%&nbsp;%';
UPDATE questions SET question_text = REPLACE(question_text, '&iacute;', 'í'), explanation = REPLACE(COALESCE(explanation, ''), '&iacute;', 'í'), options = REPLACE(options::text, '&iacute;', 'í')::jsonb WHERE question_text LIKE '%&iacute;%' OR explanation LIKE '%&iacute;%' OR options::text LIKE '%&iacute;%';
UPDATE questions SET question_text = REPLACE(question_text, '&oslash;', 'ø'), explanation = REPLACE(COALESCE(explanation, ''), '&oslash;', 'ø'), options = REPLACE(options::text, '&oslash;', 'ø')::jsonb WHERE question_text LIKE '%&oslash;%' OR explanation LIKE '%&oslash;%' OR options::text LIKE '%&oslash;%';
UPDATE questions SET question_text = REPLACE(question_text, '&Uuml;', 'Ü'), explanation = REPLACE(COALESCE(explanation, ''), '&Uuml;', 'Ü'), options = REPLACE(options::text, '&Uuml;', 'Ü')::jsonb WHERE question_text LIKE '%&Uuml;%' OR explanation LIKE '%&Uuml;%' OR options::text LIKE '%&Uuml;%';
UPDATE questions SET question_text = REPLACE(question_text, '&micro;', 'µ'), explanation = REPLACE(COALESCE(explanation, ''), '&micro;', 'µ'), options = REPLACE(options::text, '&micro;', 'µ')::jsonb WHERE question_text LIKE '%&micro;%' OR explanation LIKE '%&micro;%' OR options::text LIKE '%&micro;%';
UPDATE questions SET question_text = REPLACE(question_text, '&euml;', 'ë'), explanation = REPLACE(COALESCE(explanation, ''), '&euml;', 'ë'), options = REPLACE(options::text, '&euml;', 'ë')::jsonb WHERE question_text LIKE '%&euml;%' OR explanation LIKE '%&euml;%' OR options::text LIKE '%&euml;%';
UPDATE questions SET question_text = REPLACE(question_text, '&uacute;', 'ú'), explanation = REPLACE(COALESCE(explanation, ''), '&uacute;', 'ú'), options = REPLACE(options::text, '&uacute;', 'ú')::jsonb WHERE question_text LIKE '%&uacute;%' OR explanation LIKE '%&uacute;%' OR options::text LIKE '%&uacute;%';
UPDATE questions SET question_text = REPLACE(question_text, '&iuml;', 'ï'), explanation = REPLACE(COALESCE(explanation, ''), '&iuml;', 'ï'), options = REPLACE(options::text, '&iuml;', 'ï')::jsonb WHERE question_text LIKE '%&iuml;%' OR explanation LIKE '%&iuml;%' OR options::text LIKE '%&iuml;%';
UPDATE questions SET question_text = REPLACE(question_text, '&aelig;', 'æ'), explanation = REPLACE(COALESCE(explanation, ''), '&aelig;', 'æ'), options = REPLACE(options::text, '&aelig;', 'æ')::jsonb WHERE question_text LIKE '%&aelig;%' OR explanation LIKE '%&aelig;%' OR options::text LIKE '%&aelig;%';

-- Seed Sports (hard) questions (previously missing)
INSERT INTO questions (topic, difficulty, question_text, options, correct_answer_index, explanation)
SELECT v.topic, v.difficulty::difficulty_level, v.question_text, v.options::jsonb, v.correct_answer_index, v.explanation
FROM (VALUES
  ('Sports', 'hard', 'Prior to 2018, which car company is the only Japanese company which won the 24 Hours of Le Mans?', '["Nissan","Mazda","Toyota","Subaru"]', 1, 'Mazda is the correct answer.'),
  ('Sports', 'hard', 'Where was the Games of the XXII Olympiad held?', '["Tokyo","Los Angeles","Moscow","Barcelona"]', 2, 'Moscow is the correct answer.'),
  ('Sports', 'hard', 'Which of these Russian cities did NOT contain a stadium that was used in the 2018 FIFA World Cup?', '["Yekaterinburg","Kaliningrad","Vladivostok","Rostov-on-Don"]', 2, 'Vladivostok is the correct answer.'),
  ('Sports', 'hard', 'With which doubles partner did John McEnroe have most success?', '["Mary Carillo","Mark Woodforde","Peter Fleming","Michael Stich"]', 2, 'Peter Fleming is the correct answer.'),
  ('Sports', 'hard', 'The AHL affiliate team of the Boston Bruins is named what?', '["Providence Bruins","New Haven Bruins","Hartford Bruins","Cambridge Bruins"]', 0, 'Providence Bruins is the correct answer.'),
  ('Sports', 'hard', 'Which city features all of their professional sports teams'' jersey''s with the same color scheme?', '["Seattle","New York","Tampa Bay","Pittsburgh"]', 3, 'Pittsburgh is the correct answer.'),
  ('Sports', 'hard', 'Which is Kenesisa Bekele''s personal best at marathon?', '["2:01:12","2:01:51","2:01:41","2:01:45"]', 2, '2:01:41 is the correct answer.'),
  ('Sports', 'hard', 'Which male player won the gold medal of table tennis singles in 2016 Olympics Games?', '["Jun Mizutani (Japan)","Ma Long (China)","Vladimir Samsonov (Belarus)","Zhang Jike (China)"]', 1, 'Ma Long (China) is the correct answer.'),
  ('Sports', 'hard', 'Etihad Stadium is the home stadium for which team?', '["Arsenal","Manchester United","Blackpool","Manchester City"]', 3, 'Manchester City is the correct answer.'),
  ('Sports', 'hard', 'Who is Manchester United''s leading appearance maker?', '["Wayne Rooney","David Beckham","Eric Cantona","Ryan Giggs"]', 3, 'Ryan Giggs is the correct answer.'),
  ('Sports', 'hard', 'How many times did Martina Navratilova win the Wimbledon Singles Championship?', '["Nine","Ten","Eight","Seven"]', 0, 'Nine is the correct answer.'),
  ('Sports', 'hard', 'At which race was the 2018 F1 Drivers Championship won?', '["Abu Dhabi","United States","Mexico","Belgium"]', 2, 'Mexico is the correct answer.'),
  ('Sports', 'hard', 'What tool lends it''s name to a last-stone advantage in an end in Curling?', '["Wrench","Hammer","Screwdriver","Drill"]', 1, 'Hammer is the correct answer.'),
  ('Sports', 'hard', 'Which English football team is nicknamed ''The Tigers''?', '["Bristol City","Hull City","Manchester City","Cardiff City"]', 1, 'Hull City is the correct answer.'),
  ('Sports', 'hard', 'Who won the 1998 Daytona 500?', '["Michael Walltrip","John Anderson","Jeff Gordon","Dale Earnhardt"]', 3, 'Dale Earnhardt is the correct answer.'),
  ('Sports', 'hard', 'Which player "kung-fu kicked" a Crystal Palace fan in January 1995?', '["Mark Hughes","Eric Cantona","David Seamen","Ashley Cole"]', 1, 'Eric Cantona is the correct answer.'),
  ('Sports', 'hard', 'Which of these European cities was the first to host the modern Summer Olympic Games three times?', '["London","Rome","Athens","Paris"]', 0, 'London is the correct answer.'),
  ('Sports', 'hard', 'Which year was the third Super Bowl held?', '["1970","1968","1971","1969"]', 3, '1969 is the correct answer.'),
  ('Sports', 'hard', 'Who scored the injury time winning goal in the 1999 UEFA Champions League final between Manchester United and Bayern Munich?', '["Dwight Yorke","Andy Cole","David Beckham","Ole Gunnar Solskjær"]', 3, 'Ole Gunnar Solskjær is the correct answer.'),
  ('Sports', 'hard', 'What is "The Sport of Kings"?', '["Jousting","Fencing","Chess","Horse Racing"]', 3, 'Horse Racing is the correct answer.')
) AS v(topic, difficulty, question_text, options, correct_answer_index, explanation)
WHERE NOT EXISTS (SELECT 1 FROM questions q WHERE q.question_text = v.question_text);

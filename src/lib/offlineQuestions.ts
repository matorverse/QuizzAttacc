// Curated offline trivia question deck for local tavern duels and connectivity fallback
// 75 questions: 15 per topic (5 easy, 5 medium, 5 hard across all 5 topics)

import { EXTRA_OFFLINE_QUESTIONS } from './offlineQuestionsExtra'

export interface OfflineQuestion {
    id: string
    topic: string
    difficulty: 'easy' | 'medium' | 'hard'
    question_text: string
    options: string[]
    correct_answer_index: number
    explanation: string
}

export const OFFLINE_QUESTIONS: OfflineQuestion[] = [
    ...EXTRA_OFFLINE_QUESTIONS,
    // ==================== General Knowledge (15) ====================
    {
        id: 'q-gk-1',
        topic: 'General Knowledge',
        difficulty: 'easy',
        question_text: 'What nuts are traditionally used in the production of marzipan?',
        options: ['Peanuts', 'Walnuts', 'Pistachios', 'Almonds'],
        correct_answer_index: 3,
        explanation: 'Almonds are the essential ingredient ground into marzipan paste.',
    },
    {
        id: 'q-gk-2',
        topic: 'General Knowledge',
        difficulty: 'easy',
        question_text: 'In which cardinal direction does the Sun rise from on Earth?',
        options: ['West', 'South', 'East', 'North'],
        correct_answer_index: 2,
        explanation: 'Due to Earth’s counter-clockwise rotation, the Sun rises in the East.',
    },
    {
        id: 'q-gk-3',
        topic: 'General Knowledge',
        difficulty: 'easy',
        question_text: 'How many colors are traditionally counted in a standard rainbow?',
        options: ['8', '7', '10', '9'],
        correct_answer_index: 1,
        explanation: 'Isaac Newton defined 7 rainbow colors: Red, Orange, Yellow, Green, Blue, Indigo, and Violet.',
    },
    {
        id: 'q-gk-4',
        topic: 'General Knowledge',
        difficulty: 'easy',
        question_text: 'Which European country is famous for inventing Gouda cheese?',
        options: ['Belgium', 'The Netherlands', 'France', 'Switzerland'],
        correct_answer_index: 1,
        explanation: 'Gouda cheese is named after the Dutch city of Gouda in South Holland.',
    },
    {
        id: 'q-gk-5',
        topic: 'General Knowledge',
        difficulty: 'easy',
        question_text: 'What do sailors call the left-hand side of a boat when facing the bow?',
        options: ['Starboard', 'Stern', 'Port', 'Keel'],
        correct_answer_index: 2,
        explanation: 'Port is the left side of a vessel when looking forward toward the bow.',
    },
    {
        id: 'q-gk-6',
        topic: 'General Knowledge',
        difficulty: 'medium',
        question_text: 'What alcoholic spirit is primarily flavored with juniper berries?',
        options: ['Gin', 'Rum', 'Tequila', 'Vodka'],
        correct_answer_index: 0,
        explanation: 'Gin derives its predominant piney flavor from juniper berries (Juniperus communis).',
    },
    {
        id: 'q-gk-7',
        topic: 'General Knowledge',
        difficulty: 'medium',
        question_text: 'What was the original working name of the search engine Google in 1996?',
        options: ['BackRub', 'Netscape Navigator', 'SearchPro', 'PageRank'],
        correct_answer_index: 0,
        explanation: 'Larry Page and Sergey Brin originally called their search engine BackRub because it analyzed backlinks.',
    },
    {
        id: 'q-gk-8',
        topic: 'General Knowledge',
        difficulty: 'medium',
        question_text: 'Which is the most widely spoken first language in the Southern Hemisphere?',
        options: ['Spanish', 'French', 'English', 'Portuguese'],
        correct_answer_index: 3,
        explanation: 'Driven by Brazil’s large population south of the Equator, Portuguese is the most spoken language there.',
    },
    {
        id: 'q-gk-9',
        topic: 'General Knowledge',
        difficulty: 'medium',
        question_text: 'How many total syllables make up a traditional Japanese haiku?',
        options: ['15', '17', '19', '21'],
        correct_answer_index: 1,
        explanation: 'A traditional haiku follows a 5-7-5 syllable structure totaling 17 syllables.',
    },
    {
        id: 'q-gk-10',
        topic: 'General Knowledge',
        difficulty: 'medium',
        question_text: 'Which currency is used in both Switzerland and Liechtenstein?',
        options: ['Euro', 'Swiss Franc', 'Krone', 'Guilder'],
        correct_answer_index: 1,
        explanation: 'Liechtenstein uses the Swiss Franc under a currency union with Switzerland.',
    },
    {
        id: 'q-gk-11',
        topic: 'General Knowledge',
        difficulty: 'hard',
        question_text: 'Which typographical symbol was historically recited as the 27th letter of the English alphabet?',
        options: ['Ampersand (&)', 'Pilcrow (¶)', 'Tilde (~)', 'Interrobang (‽)'],
        correct_answer_index: 0,
        explanation: 'The ampersand (&) was recited at the end of the alphabet as "and per se and".',
    },
    {
        id: 'q-gk-12',
        topic: 'General Knowledge',
        difficulty: 'hard',
        question_text: 'What does a funambulist perform on?',
        options: ['Hot coals', 'A tightrope', 'Ice skates', 'Trapeze bars'],
        correct_answer_index: 1,
        explanation: 'Funambulism is the art of walking along a thin wire or rope at height.',
    },
    {
        id: 'q-gk-13',
        topic: 'General Knowledge',
        difficulty: 'hard',
        question_text: 'Which sovereign nation has the most official time zones when including overseas territories?',
        options: ['Russia', 'United States', 'France', 'United Kingdom'],
        correct_answer_index: 2,
        explanation: 'France spans 12 time zones due to its overseas departments and territories across the globe.',
    },
    {
        id: 'q-gk-14',
        topic: 'General Knowledge',
        difficulty: 'hard',
        question_text: 'In chess, what is the only piece capable of jumping over other pieces?',
        options: ['Rook', 'Bishop', 'Knight', 'Queen'],
        correct_answer_index: 2,
        explanation: 'The knight moves in an L-shape and may leap over intervening pieces.',
    },
    {
        id: 'q-gk-15',
        topic: 'General Knowledge',
        difficulty: 'hard',
        question_text: 'What is the Mohs hardness rating of pure diamond?',
        options: ['8', '9', '10', '12'],
        correct_answer_index: 2,
        explanation: 'Diamond sits at the top of the classical Mohs mineral hardness scale at 10.',
    },

    // ==================== Science (15) ====================
    {
        id: 'q-sci-1',
        topic: 'Science',
        difficulty: 'easy',
        question_text: 'What is the chemical formula for table salt (Sodium Chloride)?',
        options: ['NaCl', 'KCl', 'H2O', 'CO2'],
        correct_answer_index: 0,
        explanation: 'NaCl stands for Sodium (Na) and Chlorine (Cl).',
    },
    {
        id: 'q-sci-2',
        topic: 'Science',
        difficulty: 'easy',
        question_text: 'What is the closest planet to the Sun in our Solar System?',
        options: ['Venus', 'Mars', 'Mercury', 'Earth'],
        correct_answer_index: 2,
        explanation: 'Mercury orbits closest to the Sun at an average distance of ~58 million km.',
    },
    {
        id: 'q-sci-3',
        topic: 'Science',
        difficulty: 'easy',
        question_text: 'At standard sea-level pressure, at what Celsius temperature does pure water boil?',
        options: ['90°C', '100°C', '110°C', '212°C'],
        correct_answer_index: 1,
        explanation: 'Water boils at 100°C (212°F) at 1 atmosphere of pressure.',
    },
    {
        id: 'q-sci-4',
        topic: 'Science',
        difficulty: 'easy',
        question_text: 'Which planet in our Solar System is known for its prominent icy ring system?',
        options: ['Jupiter', 'Saturn', 'Uranus', 'Neptune'],
        correct_answer_index: 1,
        explanation: 'Saturn possesses the most extensive and brightest ring system made mostly of water ice.',
    },
    {
        id: 'q-sci-5',
        topic: 'Science',
        difficulty: 'easy',
        question_text: 'What gas do plants primarily absorb from the air for photosynthesis?',
        options: ['Oxygen', 'Nitrogen', 'Carbon Dioxide', 'Hydrogen'],
        correct_answer_index: 2,
        explanation: 'Plants fix carbon dioxide and water using sunlight to produce glucose and oxygen.',
    },
    {
        id: 'q-sci-6',
        topic: 'Science',
        difficulty: 'medium',
        question_text: 'What organelle is known as the powerhouse of eukaryotic cells?',
        options: ['Ribosome', 'Mitochondria', 'Golgi apparatus', 'Nucleus'],
        correct_answer_index: 1,
        explanation: 'Mitochondria generate most of the cell’s supply of adenosine triphosphate (ATP).',
    },
    {
        id: 'q-sci-7',
        topic: 'Science',
        difficulty: 'medium',
        question_text: 'What is the most abundant gas in Earth’s atmosphere by volume?',
        options: ['Oxygen', 'Carbon Dioxide', 'Argon', 'Nitrogen'],
        correct_answer_index: 3,
        explanation: 'Nitrogen makes up roughly 78.08% of Earth’s dry atmosphere.',
    },
    {
        id: 'q-sci-8',
        topic: 'Science',
        difficulty: 'medium',
        question_text: 'What is the SI unit of electrical resistance?',
        options: ['Volt', 'Ampere', 'Ohm', 'Watt'],
        correct_answer_index: 2,
        explanation: 'Electrical resistance is measured in Ohms (Ω), named after Georg Simon Ohm.',
    },
    {
        id: 'q-sci-9',
        topic: 'Science',
        difficulty: 'medium',
        question_text: 'Which chemical element has the atomic symbol Au?',
        options: ['Silver', 'Gold', 'Argon', 'Aluminum'],
        correct_answer_index: 1,
        explanation: 'Au comes from the Latin word for gold, "aurum".',
    },
    {
        id: 'q-sci-10',
        topic: 'Science',
        difficulty: 'medium',
        question_text: 'How many chromosomes are found in a typical human somatic cell?',
        options: ['23', '44', '46', '48'],
        correct_answer_index: 2,
        explanation: 'Human body cells contain 23 pairs of chromosomes, totaling 46.',
    },
    {
        id: 'q-sci-11',
        topic: 'Science',
        difficulty: 'hard',
        question_text: 'What subatomic particle was discovered by J.J. Thomson in 1897 using cathode ray tubes?',
        options: ['Proton', 'Neutron', 'Electron', 'Quark'],
        correct_answer_index: 2,
        explanation: 'J.J. Thomson discovered the electron, the first subatomic particle identified.',
    },
    {
        id: 'q-sci-12',
        topic: 'Science',
        difficulty: 'hard',
        question_text: 'What phenomenon describes the shift in frequency of a wave for an observer moving relative to its source?',
        options: ['Compton Effect', 'Doppler Effect', 'Zeeman Effect', 'Photoelectric Effect'],
        correct_answer_index: 1,
        explanation: 'Christian Doppler described the frequency shift caused by relative motion in 1842.',
    },
    {
        id: 'q-sci-13',
        topic: 'Science',
        difficulty: 'hard',
        question_text: 'Which moon of Saturn hosts a thick nitrogen-rich atmosphere and liquid methane lakes?',
        options: ['Enceladus', 'Europa', 'Titan', 'Ganymede'],
        correct_answer_index: 2,
        explanation: 'Titan is the only known moon with a dense atmosphere and stable surface liquid bodies.',
    },
    {
        id: 'q-sci-14',
        topic: 'Science',
        difficulty: 'hard',
        question_text: 'What enzyme is responsible for synthesizing RNA from a DNA template during transcription?',
        options: ['DNA Helicase', 'RNA Polymerase', 'DNA Ligase', 'Reverse Transcriptase'],
        correct_answer_index: 1,
        explanation: 'RNA polymerase unwinds DNA locally and catalyzes RNA strand synthesis.',
    },
    {
        id: 'q-sci-15',
        topic: 'Science',
        difficulty: 'hard',
        question_text: 'Which noble gas is produced naturally through the radioactive decay of radium?',
        options: ['Xenon', 'Krypton', 'Radon', 'Neon'],
        correct_answer_index: 2,
        explanation: 'Radon (Rn) is a radioactive noble gas formed directly from radium decay.',
    },

    // ==================== History (15) ====================
    {
        id: 'q-hist-1',
        topic: 'History',
        difficulty: 'easy',
        question_text: 'Who was the first President of the United States under the Constitution?',
        options: ['Thomas Jefferson', 'George Washington', 'John Adams', 'Alexander Hamilton'],
        correct_answer_index: 1,
        explanation: 'George Washington served as the first U.S. President from 1789 to 1797.',
    },
    {
        id: 'q-hist-2',
        topic: 'History',
        difficulty: 'easy',
        question_text: 'In which year did the RMS Titanic sink in the North Atlantic Ocean?',
        options: ['1912', '1905', '1920', '1898'],
        correct_answer_index: 0,
        explanation: 'The RMS Titanic struck an iceberg and sank on April 15, 1912.',
    },
    {
        id: 'q-hist-3',
        topic: 'History',
        difficulty: 'easy',
        question_text: 'Which ancient civilization built the pyramids at Giza?',
        options: ['Mesopotamian', 'Roman', 'Egyptian', 'Mayan'],
        correct_answer_index: 2,
        explanation: 'The Giza pyramid complex was built during Egypt’s Old Kingdom around 2560 BCE.',
    },
    {
        id: 'q-hist-4',
        topic: 'History',
        difficulty: 'easy',
        question_text: 'In which year did humans first walk on the Moon during Apollo 11?',
        options: ['1965', '1969', '1971', '1973'],
        correct_answer_index: 1,
        explanation: 'Neil Armstrong and Buzz Aldrin landed on the Moon on July 20, 1969.',
    },
    {
        id: 'q-hist-5',
        topic: 'History',
        difficulty: 'easy',
        question_text: 'The Berlin Wall fell in November of which year?',
        options: ['1985', '1987', '1989', '1991'],
        correct_answer_index: 2,
        explanation: 'Crowds dismantled barriers across the Berlin Wall starting on November 9, 1989.',
    },
    {
        id: 'q-hist-6',
        topic: 'History',
        difficulty: 'medium',
        question_text: 'Which ancient wonder stood in Alexandria, Egypt and guided sailors safely into harbor?',
        options: ['Colossus of Rhodes', 'Lighthouse of Alexandria', 'Hanging Gardens', 'Temple of Artemis'],
        correct_answer_index: 1,
        explanation: 'The Pharos of Alexandria was a towering lighthouse built by the Ptolemaic Kingdom.',
    },
    {
        id: 'q-hist-7',
        topic: 'History',
        difficulty: 'medium',
        question_text: 'The Magna Carta was sealed by King John of England in which year?',
        options: ['1066', '1215', '1492', '1348'],
        correct_answer_index: 1,
        explanation: 'The Magna Carta was granted at Runnymede near Windsor on June 15, 1215.',
    },
    {
        id: 'q-hist-8',
        topic: 'History',
        difficulty: 'medium',
        question_text: 'Who invented the movable-type printing press in Europe around 1440?',
        options: ['Johannes Gutenberg', 'Galileo Galilei', 'Leonardo da Vinci', 'Martin Luther'],
        correct_answer_index: 0,
        explanation: 'Johannes Gutenberg’s press in Mainz revolutionized the spread of printed books.',
    },
    {
        id: 'q-hist-9',
        topic: 'History',
        difficulty: 'medium',
        question_text: 'Which empire was ruled from the Andean capital city of Cusco?',
        options: ['Aztec', 'Inca', 'Olmec', 'Toltec'],
        correct_answer_index: 1,
        explanation: 'Cusco served as the historic capital of the Inca Empire in South America.',
    },
    {
        id: 'q-hist-10',
        topic: 'History',
        difficulty: 'medium',
        question_text: 'Which 1919 treaty officially ended the state of war between Germany and the Allied Powers after WWI?',
        options: ['Treaty of Ghent', 'Treaty of Versailles', 'Treaty of Vienna', 'Treaty of Tordesillas'],
        correct_answer_index: 1,
        explanation: 'The Treaty of Versailles was signed on June 28, 1919.',
    },
    {
        id: 'q-hist-11',
        topic: 'History',
        difficulty: 'hard',
        question_text: 'Which Roman Emperor issued the Edict of Thessalonica in 380 AD making Nicene Christianity the state religion?',
        options: ['Constantine the Great', 'Theodosius I', 'Marcus Aurelius', 'Justinian I'],
        correct_answer_index: 1,
        explanation: 'Emperor Theodosius I co-issued the Edict of Thessalonica in 380 AD.',
    },
    {
        id: 'q-hist-12',
        topic: 'History',
        difficulty: 'hard',
        question_text: 'In which battle of 1066 did William, Duke of Normandy defeat King Harold II of England?',
        options: ['Battle of Stamford Bridge', 'Battle of Hastings', 'Battle of Agincourt', 'Battle of Bannockburn'],
        correct_answer_index: 1,
        explanation: 'William the Conqueror won the Battle of Hastings on October 14, 1066.',
    },
    {
        id: 'q-hist-13',
        topic: 'History',
        difficulty: 'hard',
        question_text: 'Who was the first Prime Minister of independent India in 1947?',
        options: ['Mahatma Gandhi', 'Jawaharlal Nehru', 'Sardar Patel', 'Subhas Chandra Bose'],
        correct_answer_index: 1,
        explanation: 'Jawaharlal Nehru served as India’s first Prime Minister from 1947 until 1964.',
    },
    {
        id: 'q-hist-14',
        topic: 'History',
        difficulty: 'hard',
        question_text: 'Which maritime explorer led the expedition that completed the first circumnavigation of Earth in 1522?',
        options: ['Vasco da Gama', 'Juan Sebastián Elcano', 'Bartolomeu Dias', 'Amerigo Vespucci'],
        correct_answer_index: 1,
        explanation: 'After Ferdinand Magellan died in 1521, Juan Sebastián Elcano commanded Victoria back to Spain in 1522.',
    },
    {
        id: 'q-hist-15',
        topic: 'History',
        difficulty: 'hard',
        question_text: 'The Code of Hammurabi originated in which ancient Mesopotamian empire?',
        options: ['Assyrian', 'Babylonian', 'Hittite', 'Persian'],
        correct_answer_index: 1,
        explanation: 'King Hammurabi of Babylon promulgated one of the earliest surviving legal codes c. 1750 BCE.',
    },

    // ==================== Pop Culture (15) ====================
    {
        id: 'q-pop-1',
        topic: 'Pop Culture',
        difficulty: 'easy',
        question_text: 'What is the name of the hobbit who inherits the One Ring in "The Lord of the Rings"?',
        options: ['Samwise Gamgee', 'Frodo Baggins', 'Bilbo Baggins', 'Pippin Took'],
        correct_answer_index: 1,
        explanation: 'Frodo Baggins is tasked with bringing the One Ring to Mount Doom.',
    },
    {
        id: 'q-pop-2',
        topic: 'Pop Culture',
        difficulty: 'easy',
        question_text: 'Which British rock band released the iconic 1969 album "Abbey Road"?',
        options: ['The Rolling Stones', 'The Beatles', 'Queen', 'The Who'],
        correct_answer_index: 1,
        explanation: 'The Beatles released Abbey Road featuring the famous zebra crossing cover.',
    },
    {
        id: 'q-pop-3',
        topic: 'Pop Culture',
        difficulty: 'easy',
        question_text: 'Which fictional school of magic does Harry Potter attend?',
        options: ['Beauxbatons', 'Durmstrang', 'Hogwarts', 'Ilvermorny'],
        correct_answer_index: 2,
        explanation: 'Harry Potter attends Hogwarts School of Witchcraft and Wizardry.',
    },
    {
        id: 'q-pop-4',
        topic: 'Pop Culture',
        difficulty: 'easy',
        question_text: 'Who is Mario’s green-capped younger twin brother in Nintendo games?',
        options: ['Wario', 'Toad', 'Luigi', 'Yoshi'],
        correct_answer_index: 2,
        explanation: 'Luigi first appeared in the 1983 arcade game Mario Bros.',
    },
    {
        id: 'q-pop-5',
        topic: 'Pop Culture',
        difficulty: 'easy',
        question_text: 'Which Pixar movie features toys named Woody and Buzz Lightyear?',
        options: ['Monsters, Inc.', 'Toy Story', 'Finding Nemo', 'The Incredibles'],
        correct_answer_index: 1,
        explanation: 'Toy Story (1995) was Pixar’s debut feature-length animated film.',
    },
    {
        id: 'q-pop-6',
        topic: 'Pop Culture',
        difficulty: 'medium',
        question_text: 'In the Marvel Cinematic Universe, what fictional African nation is ruled by King T’Challa?',
        options: ['Latveria', 'Sokovia', 'Wakanda', 'Genosha'],
        correct_answer_index: 2,
        explanation: 'Wakanda is the technologically advanced homeland of Black Panther.',
    },
    {
        id: 'q-pop-7',
        topic: 'Pop Culture',
        difficulty: 'medium',
        question_text: 'What was the first feature-length animated film released by Walt Disney Studios in 1937?',
        options: ['Pinocchio', 'Snow White and the Seven Dwarfs', 'Bambi', 'Fantasia'],
        correct_answer_index: 1,
        explanation: 'Snow White and the Seven Dwarfs premiered in December 1937.',
    },
    {
        id: 'q-pop-8',
        topic: 'Pop Culture',
        difficulty: 'medium',
        question_text: 'Which 2019 South Korean film became the first non-English language movie to win the Academy Award for Best Picture?',
        options: ['Oldboy', 'Minari', 'Parasite', 'Train to Busan'],
        correct_answer_index: 2,
        explanation: 'Bong Joon-ho’s Parasite won four Oscars at the 92nd Academy Awards.',
    },
    {
        id: 'q-pop-9',
        topic: 'Pop Culture',
        difficulty: 'medium',
        question_text: 'In "Breaking Bad", what alias does chemistry teacher Walter White use in the drug trade?',
        options: ['Gustavo', 'Heisenberg', 'Cap’n Cook', 'Saul'],
        correct_answer_index: 1,
        explanation: 'Walter White adopts the pseudonym Heisenberg after physicist Werner Heisenberg.',
    },
    {
        id: 'q-pop-10',
        topic: 'Pop Culture',
        difficulty: 'medium',
        question_text: 'Which Studio Ghibli film features the spirit No-Face and a magical bathhouse?',
        options: ['My Neighbor Totoro', 'Princess Mononoke', 'Spirited Away', 'Howl’s Moving Castle'],
        correct_answer_index: 2,
        explanation: 'Hayao Miyazaki’s Spirited Away (2001) won the Academy Award for Best Animated Feature.',
    },
    {
        id: 'q-pop-11',
        topic: 'Pop Culture',
        difficulty: 'hard',
        question_text: 'Who directed the 1982 cult sci-fi film "Blade Runner" starring Harrison Ford?',
        options: ['Stanley Kubrick', 'James Cameron', 'Ridley Scott', 'Steven Spielberg'],
        correct_answer_index: 2,
        explanation: 'Ridley Scott directed Blade Runner, loosely adapted from Philip K. Dick’s novel.',
    },
    {
        id: 'q-pop-12',
        topic: 'Pop Culture',
        difficulty: 'hard',
        question_text: 'Which 1927 German expressionist science-fiction film was directed by Fritz Lang?',
        options: ['Nosferatu', 'Metropolis', 'The Cabinet of Dr. Caligari', 'Solaris'],
        correct_answer_index: 1,
        explanation: 'Fritz Lang directed the landmark silent sci-fi film Metropolis (1927).',
    },
    {
        id: 'q-pop-13',
        topic: 'Pop Culture',
        difficulty: 'hard',
        question_text: 'Which composer wrote the iconic film scores for "Jaws", "Star Wars", and "Jurassic Park"?',
        options: ['Danny Elfman', 'John Williams', 'Alan Silvestri', 'Ennio Morricone'],
        correct_answer_index: 1,
        explanation: 'John Williams has received 54 Academy Award nominations across five decades of film music.',
    },
    {
        id: 'q-pop-14',
        topic: 'Pop Culture',
        difficulty: 'hard',
        question_text: 'In "Twin Peaks", what was the name of the fictional Washington town’s local diner famous for cherry pie?',
        options: ['Double R Diner', 'Luke’s Diner', 'Mel’s Drive-In', 'Central Perk'],
        correct_answer_index: 0,
        explanation: 'Norma Jennings’ Double R Diner is a central landmark in David Lynch’s Twin Peaks.',
    },
    {
        id: 'q-pop-15',
        topic: 'Pop Culture',
        difficulty: 'hard',
        question_text: 'Which 1994 Quentin Tarantino film won the Palme d’Or at the Cannes Film Festival?',
        options: ['Reservoir Dogs', 'Pulp Fiction', 'Jackie Brown', 'True Romance'],
        correct_answer_index: 1,
        explanation: 'Pulp Fiction won the 1994 Palme d’Or and the Oscar for Best Original Screenplay.',
    },

    // ==================== Sports (15) ====================
    {
        id: 'q-sp-1',
        topic: 'Sports',
        difficulty: 'easy',
        question_text: 'How many players are on the court for one team in a regulation basketball game?',
        options: ['6', '5', '7', '4'],
        correct_answer_index: 1,
        explanation: 'Basketball is played with 5 players per team on the court.',
    },
    {
        id: 'q-sp-2',
        topic: 'Sports',
        difficulty: 'easy',
        question_text: 'In bowling, what term refers to knocking down all 10 pins with your first roll?',
        options: ['Spare', 'Strike', 'Split', 'Turkey'],
        correct_answer_index: 1,
        explanation: 'A strike knocks down all 10 pins on the first delivery of a frame.',
    },
    {
        id: 'q-sp-3',
        topic: 'Sports',
        difficulty: 'easy',
        question_text: 'Which sport uses a shuttlecock hit across a net?',
        options: ['Squash', 'Tennis', 'Badminton', 'Table Tennis'],
        correct_answer_index: 2,
        explanation: 'Badminton players volley a feathered or synthetic shuttlecock.',
    },
    {
        id: 'q-sp-4',
        topic: 'Sports',
        difficulty: 'easy',
        question_text: 'How many rings appear on the official Olympic Games flag?',
        options: ['4', '5', '6', '7'],
        correct_answer_index: 1,
        explanation: 'Five interlocking rings symbolize the union of the five inhabited continents.',
    },
    {
        id: 'q-sp-5',
        topic: 'Sports',
        difficulty: 'easy',
        question_text: 'In baseball, how many strikes result in a batter striking out?',
        options: ['2', '3', '4', '5'],
        correct_answer_index: 1,
        explanation: 'Three strikes constitute an out in baseball.',
    },
    {
        id: 'q-sp-6',
        topic: 'Sports',
        difficulty: 'medium',
        question_text: 'Which nation has won the most FIFA Men’s World Cup tournaments in history?',
        options: ['Germany', 'Italy', 'Brazil', 'Argentina'],
        correct_answer_index: 2,
        explanation: 'Brazil has won 5 FIFA World Cup titles (1958, 1962, 1970, 1994, 2002).',
    },
    {
        id: 'q-sp-7',
        topic: 'Sports',
        difficulty: 'medium',
        question_text: 'In tennis, what specific score term represents zero points?',
        options: ['Deuce', 'Love', 'Fault', 'Nil'],
        correct_answer_index: 1,
        explanation: 'Love symbolizes a score of zero in tennis scoring.',
    },
    {
        id: 'q-sp-8',
        topic: 'Sports',
        difficulty: 'medium',
        question_text: 'In golf, what term describes completing a hole in two strokes under par?',
        options: ['Birdie', 'Eagle', 'Albatross', 'Bogey'],
        correct_answer_index: 1,
        explanation: 'One under par is a birdie, two under par is an eagle, and three under is an albatross.',
    },
    {
        id: 'q-sp-9',
        topic: 'Sports',
        difficulty: 'medium',
        question_text: 'Which Grand Slam tennis tournament is played on grass courts?',
        options: ['US Open', 'French Open', 'Wimbledon', 'Australian Open'],
        correct_answer_index: 2,
        explanation: 'The Championships at Wimbledon is the oldest tennis tournament and the only major played on grass.',
    },
    {
        id: 'q-sp-10',
        topic: 'Sports',
        difficulty: 'medium',
        question_text: 'How many points is a touchdown worth in American football before the extra-point attempt?',
        options: ['3', '5', '6', '7'],
        correct_answer_index: 2,
        explanation: 'A touchdown scores 6 points, followed by a 1-point kick or 2-point conversion try.',
    },
    {
        id: 'q-sp-11',
        topic: 'Sports',
        difficulty: 'hard',
        question_text: 'How many meters is an official Olympic swimming pool in length?',
        options: ['25 meters', '50 meters', '75 meters', '100 meters'],
        correct_answer_index: 1,
        explanation: 'An Olympic-size long-course pool measures 50 meters in length.',
    },
    {
        id: 'q-sp-12',
        topic: 'Sports',
        difficulty: 'hard',
        question_text: 'Prior to 2018, which Japanese car manufacturer was the only one to win the 24 Hours of Le Mans?',
        options: ['Nissan', 'Mazda', 'Toyota', 'Honda'],
        correct_answer_index: 1,
        explanation: 'Mazda won the 1991 24 Hours of Le Mans with the rotary-powered 787B.',
    },
    {
        id: 'q-sp-13',
        topic: 'Sports',
        difficulty: 'hard',
        question_text: 'In curling, what nickname is given to the final stone thrown in an end?',
        options: ['Skip', 'Hammer', 'Sweeper', 'Button'],
        correct_answer_index: 1,
        explanation: 'Holding the "hammer" gives a team the strategic advantage of throwing last in an end.',
    },
    {
        id: 'q-sp-14',
        topic: 'Sports',
        difficulty: 'hard',
        question_text: 'Which city became the first to host the modern Summer Olympic Games three times?',
        options: ['Paris', 'London', 'Los Angeles', 'Athens'],
        correct_answer_index: 1,
        explanation: 'London hosted the Summer Olympics in 1908, 1948, and 2012 before Paris reached three in 2024.',
    },
    {
        id: 'q-sp-15',
        topic: 'Sports',
        difficulty: 'hard',
        question_text: 'Who holds the all-time competitive appearance record for Manchester United F.C.?',
        options: ['Bobby Charlton', 'Paul Scholes', 'Ryan Giggs', 'Wayne Rooney'],
        correct_answer_index: 2,
        explanation: 'Ryan Giggs made 963 official appearances for Manchester United between 1991 and 2014.',
    },
]

function shuffle<T>(items: T[]): T[] {
    const arr = [...items]
    for (let i = arr.length - 1; i > 0; i--) {
        const j = Math.floor(Math.random() * (i + 1))
        ;[arr[i], arr[j]] = [arr[j], arr[i]]
    }
    return arr
}

/**
 * Selects offline questions using a strict relevance cascade:
 * 1. Exact (topic + difficulty)
 * 2. Remaining same-topic questions
 * 3. Cross-topic fallback only if needed
 */
export function getOfflineQuestions(topic?: string, difficulty?: string, count: number = 5): OfflineQuestion[] {
    const selected: OfflineQuestion[] = []
    const usedIds = new Set<string>()
    const normTopic = topic?.trim().toLowerCase()

    const addFrom = (candidates: OfflineQuestion[]) => {
        for (const q of shuffle(candidates)) {
            if (selected.length >= count) break
            if (!usedIds.has(q.id)) {
                usedIds.add(q.id)
                selected.push(q)
            }
        }
    }

    if (normTopic && difficulty) {
        addFrom(
            OFFLINE_QUESTIONS.filter(
                (q) => q.topic.toLowerCase() === normTopic && q.difficulty === difficulty
            )
        )
    }

    if (normTopic && selected.length < count) {
        addFrom(OFFLINE_QUESTIONS.filter((q) => q.topic.toLowerCase() === normTopic))
    }

    if (difficulty && selected.length < count) {
        addFrom(OFFLINE_QUESTIONS.filter((q) => q.difficulty === difficulty))
    }

    if (selected.length < count) {
        addFrom(OFFLINE_QUESTIONS)
    }

    return selected
}

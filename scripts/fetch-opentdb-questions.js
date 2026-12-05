import fs from 'fs'
import path from 'path'
import { fileURLToPath } from 'url'

const __filename = fileURLToPath(import.meta.url)
const __dirname = path.dirname(__filename)

const CATEGORY_MAP = [
  { topic: 'General Knowledge', categoryIds: [9, 22] }, // General Knowledge, Geography
  { topic: 'Science', categoryIds: [17, 18, 19] },       // Science & Nature, Computers, Mathematics
  { topic: 'History', categoryIds: [23, 20] },           // History, Mythology
  { topic: 'Pop Culture', categoryIds: [11, 12, 14, 15] },// Film, Music, Television, Video Games
  { topic: 'Sports', categoryIds: [21] },                // Sports
  { topic: 'Movies', categoryIds: [11] },                // Entertainment: Film
  { topic: 'TV Shows', categoryIds: [14] },              // Entertainment: Television
  { topic: 'Video Games', categoryIds: [15] },           // Entertainment: Video Games
  { topic: 'Music', categoryIds: [12] },                 // Entertainment: Music
  { topic: 'Anime & Manga', categoryIds: [31] },         // Japanese Anime & Manga
  { topic: 'Mythology', categoryIds: [20] },             // Mythology
  { topic: 'Geography', categoryIds: [22] },             // Geography
  { topic: 'Tech & Computing', categoryIds: [18] },      // Science: Computers
  { topic: 'Comics', categoryIds: [29] },                // Entertainment: Comics
  { topic: 'Marvel', categoryIds: [29] },                // Entertainment: Comics (Marvel focus)
]

const DIFFICULTIES = ['easy', 'medium', 'hard']

const NAMED_ENTITIES = {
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

function decodeHTMLEntities(text) {
  if (!text) return ''
  return text
    .replace(/&#(\d+);/g, (_, dec) => String.fromCodePoint(Number(dec)))
    .replace(/&#x([0-9a-fA-F]+);/g, (_, hex) => String.fromCodePoint(parseInt(hex, 16)))
    .replace(/&([a-zA-Z]+);/g, (match, name) =>
      Object.prototype.hasOwnProperty.call(NAMED_ENTITIES, name) ? NAMED_ENTITIES[name] : match
    )
}

function escapeSQL(text) {
  return text.replace(/'/g, "''")
}

const delay = (ms) => new Promise((resolve) => setTimeout(resolve, ms))

async function fetchCategoryQuestions(categoryId, difficulty, retries = 3) {
  for (const amount of [30, 20, 15, 10]) {
    const url = `https://opentdb.com/api.php?amount=${amount}&category=${categoryId}&difficulty=${difficulty}&type=multiple`
    console.log(`Fetching category ${categoryId} (${difficulty}, amount=${amount})...`)

    for (let attempt = 1; attempt <= retries; attempt++) {
      try {
        const res = await fetch(url, { signal: AbortSignal.timeout(8000) })
        if (res.status === 429 || res.status === 503) {
          console.warn(`Rate limited (attempt ${attempt}/${retries}). Waiting 6 seconds...`)
          await delay(6000)
          continue
        }
        if (!res.ok) {
          console.warn(`HTTP error ${res.status}: ${res.statusText}`)
          return []
        }
        const data = await res.json()
        if (data.response_code === 0 && data.results) {
          return data.results
        }
        if (data.response_code === 1) {
          console.warn(`Insufficient results for amount=${amount}; trying smaller batch...`)
          break
        }
        if (data.response_code === 5) {
          console.warn('Rate limited by OpenTDB (code 5). Waiting 6s...')
          await delay(6000)
          continue
        }
        return []
      } catch (err) {
        console.error(`Fetch error (attempt ${attempt}):`, err.message)
        await delay(3000)
      }
    }
  }
  return []
}

async function main() {
  const allQuestions = []
  const questionTextsSeen = new Set()

  for (const group of CATEGORY_MAP) {
    const topicName = group.topic
    console.log(`\n========================================`)
    console.log(`Processing Topic: ${topicName}`)
    console.log(`========================================`)

    for (const catId of group.categoryIds) {
      for (const diff of DIFFICULTIES) {
        const rawList = await fetchCategoryQuestions(catId, diff)

        for (const item of rawList) {
          const qText = decodeHTMLEntities(item.question).trim()
          if (!qText || questionTextsSeen.has(qText.toLowerCase())) continue
          questionTextsSeen.add(qText.toLowerCase())

          const correctAns = decodeHTMLEntities(item.correct_answer).trim()
          const incorrects = item.incorrect_answers.map((a) => decodeHTMLEntities(a).trim())

          const options = [correctAns, ...incorrects]
          for (let i = options.length - 1; i > 0; i--) {
            const j = Math.floor(Math.random() * (i + 1))
            ;[options[i], options[j]] = [options[j], options[i]]
          }

          const correctIndex = options.indexOf(correctAns)

          allQuestions.push({
            topic: topicName,
            difficulty: diff,
            questionText: qText,
            options,
            correctAnswerIndex: correctIndex,
            explanation: `${correctAns} is the correct answer.`,
          })
        }

        // Wait 5.5 seconds between OpenTDB API requests to prevent 429 rate limits
        await delay(5500)
      }
    }
  }

  console.log(`\nTotal unique trivia questions collected: ${allQuestions.length}`)

  let sqlContent = `-- Quizexe OpenTDB Questions Seed Migration\n`
  sqlContent += `-- Generated ${new Date().toISOString()} from Open Trivia Database\n`
  sqlContent += `-- Total Questions: ${allQuestions.length}\n\n`

  const chunkSize = 25
  for (let i = 0; i < allQuestions.length; i += chunkSize) {
    const chunk = allQuestions.slice(i, i + chunkSize)
    sqlContent += `INSERT INTO questions (topic, difficulty, question_text, options, correct_answer_index, explanation) VALUES\n`

    const rows = chunk.map((q) => {
      const topic = escapeSQL(q.topic)
      const diff = q.difficulty
      const qText = escapeSQL(q.questionText)
      const optionsJson = escapeSQL(JSON.stringify(q.options))
      const correctIdx = q.correctAnswerIndex
      const explanation = escapeSQL(q.explanation)

      return `('${topic}', '${diff}', '${qText}', '${optionsJson}', ${correctIdx}, '${explanation}')`
    })

    sqlContent += rows.join(',\n') + ';\n\n'
  }

  const outputPath = path.join(__dirname, '..', 'supabase', 'migrations', '2026021601_seed_questions.sql')
  fs.writeFileSync(outputPath, sqlContent, 'utf-8')
  console.log(`Successfully written ${allQuestions.length} OpenTDB questions to: ${outputPath}`)
}

main()

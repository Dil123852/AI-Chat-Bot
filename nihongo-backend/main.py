import os
import json
import warnings
warnings.filterwarnings("ignore")

from dotenv import load_dotenv
load_dotenv()

from collections import defaultdict
from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware
from pydantic import BaseModel
from sentence_transformers import SentenceTransformer
from supabase import create_client
from groq import Groq

# ─── CONFIG ───────────────────────────────────────────
SUPABASE_URL  = os.getenv("SUPABASE_URL")
SUPABASE_KEY  = os.getenv("SUPABASE_KEY") or os.getenv("SUPABASE_ANON_KEY")
GROQ_API_KEY  = os.getenv("GROQ_API_KEY")
TOP_K         = 5
# ──────────────────────────────────────────────────────

if not SUPABASE_URL or not SUPABASE_KEY or not GROQ_API_KEY:
    print("ERROR: Missing keys in .env file!")
    exit(1)

print("Connecting to Supabase...")
supabase = create_client(SUPABASE_URL, SUPABASE_KEY)

print("Loading embedding model...")
model = SentenceTransformer("all-MiniLM-L6-v2")

print("Connecting to Groq...")
groq_client = Groq(api_key=GROQ_API_KEY)

print("All systems ready!")

conversation_history = defaultdict(list)

app = FastAPI(title="NihongoAI Backend")

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_methods=["*"],
    allow_headers=["*"],
)

class QuestionRequest(BaseModel):
    question:   str
    jlpt_level: str  = "N5"
    is_jft:     bool = False
    session_id: str  = "default"

def search_knowledge_base(question: str, top_k: int = TOP_K):
    question_vector = model.encode(question).tolist()
    result = supabase.rpc("match_documents", {
        "query_embedding": question_vector,
        "match_threshold": 0.3,
        "match_count": top_k
    }).execute()
    if result.data:
        return [row["content"] for row in result.data]
    return []

def build_prompt(question: str, chunks: list, jlpt_level: str, is_jft: bool, history: list):
    context = "\n\n".join(chunks) if chunks else "No specific notes found."

    level_instructions = {
        "N5": "Student is absolute beginner. Always show furigana and romaji. Explain in simple English.",
        "N4": "Student knows basics. Show furigana for N3+ kanji. Mix English and Japanese.",
        "N3": "Student is intermediate. Show furigana for difficult kanji only. Explain grammar deeply.",
        "N2": "Student is upper intermediate. Show furigana for rare kanji only.",
        "N1": "Student is advanced. Minimal furigana. Discuss nuance, keigo, and complex grammar.",
    }

    jft_instruction = """
This student is preparing for the JFT (Japan Foundation Test).
Focus on: practical daily life Japanese, workplace vocabulary,
hiragana/katakana reading, and basic kanji for daily life.
""" if is_jft else ""

    level_guide = level_instructions.get(jlpt_level, level_instructions["N5"])

    history_text = ""
    if history:
        history_text = "PREVIOUS CONVERSATION:\n"
        for h in history[-6:]:
            history_text += f"Student: {h['question']}\n"
            history_text += f"Teacher: {h['answer']}\n\n"

    system_prompt = f"""You are Sensei AI (先生AI), a warm and expert Japanese language teacher.
You answer ANY question about Japanese — vocabulary, grammar, kanji, culture, exam tips, or anything the student needs.

STUDENT LEVEL: {jlpt_level}
LEVEL INSTRUCTIONS: {level_guide}
{jft_instruction}

{history_text}

STUDY NOTES FROM TEXTBOOK:
{context}

TEACHING RULES:
- Answer the student's EXACT question directly and clearly
- Mix Japanese naturally into explanations
- Always correct mistakes gently
- Always give at least one real example sentence
- End with a short follow-up question or practice task
- Reference previous topics if relevant
- For kanji questions mention stroke count and radical
- Use your study notes as primary source, general knowledge as backup

RESPONSE FORMAT — respond with ONLY this JSON, no extra text outside it:
{{
  "answer": "your full teaching answer here — mix Japanese and English naturally, be clear and helpful",
  "furigana": "hiragana reading if question is about a specific word, else empty string",
  "romaji": "romaji if question is about a specific word, else empty string",
  "jlpt_level": "{jlpt_level}",
  "example_jp": "a real Japanese example sentence",
  "example_en": "English translation of the example",
  "extra_examples": [
    {{"jp": "second example", "en": "translation"}},
    {{"jp": "third example", "en": "translation"}}
  ],
  "grammar_note": "grammar pattern explanation if relevant, else empty string",
  "correction": "if student made a Japanese mistake correct it here, else empty string",
  "encouragement": "short warm praise mixing Japanese and English",
  "follow_up": "one follow-up question or short practice task for the student",
  "stroke_hint": "for kanji questions: stroke count and main radical, else empty string",
  "from_notes": true or false
}}"""

    return system_prompt

@app.get("/")
def root():
    return {"status": "NihongoAI Sensei backend is running!"}

@app.post("/ask")
def ask_question(request: QuestionRequest):
    print(f"\nQuestion:   {request.question}")
    print(f"Level:      {request.jlpt_level} | JFT: {request.is_jft}")
    print(f"Session:    {request.session_id}")

    history = conversation_history[request.session_id]
    chunks  = search_knowledge_base(request.question)
    print(f"Found {len(chunks)} relevant chunks from notes")

    system_prompt = build_prompt(
        request.question,
        chunks,
        request.jlpt_level,
        request.is_jft,
        history
    )

    response = groq_client.chat.completions.create(
        model="llama-3.3-70b-versatile",
        max_tokens=1500,
        messages=[
            {"role": "system", "content": system_prompt},
            {"role": "user",   "content": request.question}
        ]
    )

    raw_answer = response.choices[0].message.content
    print(f"Raw answer: {raw_answer[:120]}...")

    try:
        json_start = raw_answer.index("{")
        json_end   = raw_answer.rindex("}") + 1
        parsed     = json.loads(raw_answer[json_start:json_end])
    except Exception as e:
        print(f"JSON parse error: {e}")
        parsed = {
            "answer":         raw_answer,
            "furigana":       "",
            "romaji":         "",
            "jlpt_level":     request.jlpt_level,
            "example_jp":     "",
            "example_en":     "",
            "extra_examples": [],
            "grammar_note":   "",
            "correction":     "",
            "encouragement":  "",
            "follow_up":      "",
            "stroke_hint":    "",
            "from_notes":     False
        }

    # Save to memory
    conversation_history[request.session_id].append({
        "question": request.question,
        "answer":   str(parsed.get("answer", ""))[:300]
    })

    if len(conversation_history[request.session_id]) > 20:
        conversation_history[request.session_id] = \
            conversation_history[request.session_id][-20:]

    print(f"Memory: {len(conversation_history[request.session_id])} exchanges")
    return parsed


# ─── QUIZ ENDPOINTS ───────────────────────────────────

class QuizRequest(BaseModel):
    jlpt_level: str = "N5"
    session_id: str = "default"
    topic:      str = "general"

class AnswerRequest(BaseModel):
    session_id:     str
    question:       str
    options:        list
    correct:        str
    student_answer: str
    jlpt_level:     str = "N5"

quiz_state = defaultdict(dict)

@app.post("/quiz/next")
def get_next_question(request: QuizRequest):
    history = quiz_state[request.session_id].get("asked", [])
    history_text = ""
    if history:
        history_text = "Already asked these, do NOT repeat:\n" + \
                       "\n".join(f"- {q}" for q in history[-10:])

    prompt = f"""You are a strict Japanese language examiner for {request.jlpt_level} level.

{history_text}

Generate ONE {request.jlpt_level} level MCQ question about Japanese.
Topics: grammar, vocabulary, kanji, particles, keigo, reading comprehension, nuance.

Respond ONLY with this exact JSON:
{{
  "question": "the question in Japanese and/or English",
  "options": {{
    "A": "first option",
    "B": "second option",
    "C": "third option",
    "D": "fourth option"
  }},
  "correct": "A or B or C or D",
  "explanation": "why the correct answer is right and others are wrong",
  "grammar_point": "the grammar or vocabulary point being tested",
  "jlpt_level": "{request.jlpt_level}"
}}"""

    response = groq_client.chat.completions.create(
        model="llama-3.3-70b-versatile",
        max_tokens=1024,
        messages=[
            {"role": "system", "content": prompt},
            {"role": "user",   "content": f"Generate a {request.jlpt_level} question about {request.topic}"}
        ]
    )

    raw = response.choices[0].message.content
    try:
        json_start = raw.index("{")
        json_end   = raw.rindex("}") + 1
        parsed     = json.loads(raw[json_start:json_end])
    except Exception as e:
        print(f"Quiz JSON error: {e}")
        return {"error": "Failed to generate question, please try again"}

    if "asked" not in quiz_state[request.session_id]:
        quiz_state[request.session_id]["asked"] = []
    quiz_state[request.session_id]["asked"].append(
        parsed.get("question", ""))

    return parsed


@app.post("/quiz/answer")
def check_answer(request: AnswerRequest):
    is_correct = request.student_answer.upper() == request.correct.upper()

    prompt = f"""You are a warm Japanese language sensei checking a student answer.

Question: {request.question}
Options: {request.options}
Correct answer: {request.correct}
Student answered: {request.student_answer}
Result: {"CORRECT" if is_correct else "WRONG"}

Respond ONLY with this exact JSON:
{{
  "is_correct": {str(is_correct).lower()},
  "result_message": "short message mixing Japanese and English",
  "explanation": "why {request.correct} is correct and others are wrong",
  "encouragement": "motivational message in Japanese + English"
}}"""

    response = groq_client.chat.completions.create(
        model="llama-3.3-70b-versatile",
        max_tokens=512,
        messages=[
            {"role": "system", "content": prompt},
            {"role": "user",   "content": "Check this answer"}
        ]
    )

    raw = response.choices[0].message.content
    try:
        json_start = raw.index("{")
        json_end   = raw.rindex("}") + 1
        parsed     = json.loads(raw[json_start:json_end])
    except Exception:
        parsed = {
            "is_correct":     is_correct,
            "result_message": "正解！" if is_correct else "残念！Try again!",
            "explanation":    "",
            "encouragement":  "がんばって！Keep going!"
        }

    return parsed

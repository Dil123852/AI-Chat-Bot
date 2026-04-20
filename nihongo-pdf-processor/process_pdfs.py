import os
import warnings
warnings.filterwarnings("ignore")

from dotenv import load_dotenv
load_dotenv()

from pypdf import PdfReader
from langchain.text_splitter import RecursiveCharacterTextSplitter
from sentence_transformers import SentenceTransformer
from supabase import create_client
from tqdm import tqdm

# ─── CONFIG ───────────────────────────────────────────
SUPABASE_URL  = os.getenv("SUPABASE_URL")
SUPABASE_KEY  = os.getenv("SUPABASE_KEY")
PDF_FOLDER    = "./pdfs"
CHUNK_SIZE    = 500
CHUNK_OVERLAP = 50
# ──────────────────────────────────────────────────────

# Safety check
if not SUPABASE_URL or not SUPABASE_KEY:
    print("ERROR: SUPABASE_URL or SUPABASE_KEY missing in .env file!")
    exit(1)

print("Connecting to Supabase...")
supabase = create_client(SUPABASE_URL, SUPABASE_KEY)
print("Connected!")

print("Loading embedding model...")
model = SentenceTransformer("all-MiniLM-L6-v2")
print("Model loaded!")

splitter = RecursiveCharacterTextSplitter(
    chunk_size=CHUNK_SIZE,
    chunk_overlap=CHUNK_OVERLAP,
    separators=["\n\n", "\n", "。", ".", " "]
)

def extract_text_from_pdf(pdf_path):
    reader = PdfReader(pdf_path)
    text = ""
    for page in reader.pages:
        extracted = page.extract_text()
        if extracted:
            text += extracted + "\n"
    return text

def detect_jlpt_level(text):
    text_lower = text.lower()
    if any(word in text_lower for word in ["n1", "jlpt n1", "advanced"]):
        return "N1"
    elif any(word in text_lower for word in ["n2", "jlpt n2"]):
        return "N2"
    elif any(word in text_lower for word in ["n3", "jlpt n3", "intermediate"]):
        return "N3"
    elif any(word in text_lower for word in ["n4", "jlpt n4"]):
        return "N4"
    elif any(word in text_lower for word in ["jft", "japanese foundation"]):
        return "JFT"
    else:
        return "N5"

def process_all_pdfs():
    pdf_files = [f for f in os.listdir(PDF_FOLDER) if f.endswith(".pdf")]

    if not pdf_files:
        print(f"No PDFs found in {PDF_FOLDER} folder!")
        return

    print(f"\nFound {len(pdf_files)} PDF files")
    total_chunks = 0

    for pdf_file in pdf_files:
        pdf_path = os.path.join(PDF_FOLDER, pdf_file)
        print(f"\nProcessing: {pdf_file}")

        text = extract_text_from_pdf(pdf_path)

        if not text.strip():
            print(f"  Warning: No text found in {pdf_file} - might be scanned PDF")
            continue

        print(f"  Extracted {len(text)} characters")

        chunks = splitter.split_text(text)
        print(f"  Split into {len(chunks)} chunks")

        uploaded = 0
        for i, chunk in enumerate(tqdm(chunks, desc="  Uploading")):
            if len(chunk.strip()) < 50:
                continue

            embedding = model.encode(chunk).tolist()

            supabase.table("documents").insert({
                "content": chunk,
                "metadata": {
                    "source": pdf_file,
                    "chunk": i,
                    "jlpt_hint": detect_jlpt_level(chunk)
                },
                "embedding": embedding
            }).execute()

            uploaded += 1

        total_chunks += uploaded
        print(f"  Done! {uploaded} chunks uploaded from {pdf_file}")

    print(f"\nAll done! Total chunks uploaded: {total_chunks}")
    print("Go to Supabase Table Editor to verify your data!")

if __name__ == "__main__":
    process_all_pdfs()
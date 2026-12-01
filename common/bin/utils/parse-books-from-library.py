#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.14"
# dependencies = [
#     "pillow>=12.2.0",
# ]
# ///
"""
Sincronizador avanzado Calibre/KOReader -> Obsidian.
Metadatos reducidos a lo esencial, progreso en % exacto (>5% para "reading") y portadas.
Los highlights nuevos se añaden al final de la sección "## Highlights" sin tocar
nada de lo que hayas escrito a mano.
Notificaciones en texto plano. Si un libro terminado figura como no terminado
en KOReader, se pregunta antes de revertir el estado.
"""

import json
import os
import re
import sqlite3
import sys

from PIL import Image

# --- RUTAS REALES ---
LIBRARY_PATH = os.path.expanduser("~/Library/")
PATH_DB = os.path.join(LIBRARY_PATH, "metadata.db")

OBSIDIAN_VAULT = os.path.expanduser(
    "~/Documents/Obsidian/30_areas/01_library/books_vault/"
)
OBSIDIAN_COVERS = os.path.expanduser(
    "~/Documents/Obsidian/99_attachments/covers/book-covers/"
)

os.makedirs(OBSIDIAN_VAULT, exist_ok=True)
os.makedirs(OBSIDIAN_COVERS, exist_ok=True)

valid_ext = ("epub", "azw3", "mobi")
BOOKS_PROCESSED = set()


# --- NOTIFICACIONES ---
def notify(msg):
    print(msg)


def ask_yes_no(question):
    """Pregunta sí/no. Sin terminal interactiva (cron, launchd) devuelve False."""
    if not sys.stdin.isatty():
        return False
    try:
        answer = input(f"{question} [s/N]: ").strip().lower()
    except EOFError:
        return False
    return answer in ("s", "si", "sí", "y", "yes")


def notify_highlights(book, new):
    n = len(new)
    plural = "s" if n != 1 else ""
    notify(f"{book}: {n} highlight{plural} nuevo{plural}")
    for h in new[:2]:
        preview = h if len(h) <= 80 else h[:77] + "..."
        notify(f'  "{preview}"')
    if n > 2:
        notify(f"  y {n - 2} más")


# --- LECTURA DE KOREADER ---
def get_koreader_data(db_path):
    koreader_data = {}
    if not os.path.exists(db_path):
        notify(f"No se encontró la base de datos en {db_path}.")
        return koreader_data

    conn = sqlite3.connect(db_path)
    cursor = conn.cursor()

    try:
        cursor.execute("SELECT id FROM custom_columns WHERE label = 'ko_sidecar'")
        col_row = cursor.fetchone()
        if not col_row:
            return koreader_data

        table_name = f"custom_column_{col_row[0]}"
        cursor.execute(
            f"SELECT b.title, c.value FROM books b JOIN {table_name} c ON b.id = c.book WHERE c.value IS NOT NULL AND c.value != ''"
        )

        for title, raw_json in cursor.fetchall():
            safe_title = title.replace("/", "-").replace(":", "-")
            try:
                data = json.loads(raw_json)
            except:
                continue

            raw_progress = 0.0

            # 1. Intentar obtener el progreso
            if "percent_finished" in data:
                raw_progress = float(data.get("percent_finished", 0.0))
            elif "stats" in data and isinstance(data["stats"], dict):
                raw_progress = float(data["stats"].get("performance", 0.0))

            # Convertir decimal (0.45) a entero para Obsidian (45)
            if 0 < raw_progress <= 1.0:
                progress = int(raw_progress * 100)
            elif raw_progress > 1.0:
                progress = min(int(raw_progress), 100)
            else:
                progress = 0

            # Lógica de estados con barrera del 5% y marca completed
            status = "to read"
            summary_status = str(data.get("summary", {}).get("status", "")).lower()

            if progress >= 100 or summary_status in ["completed", "complete"]:
                progress = 100
                status = "finished"
            elif progress >= 5:
                status = "reading"
            else:
                progress = 0
                status = "to read"

            # 2. Extraer los subrayados/highlights
            notes_dict = {}
            if isinstance(data.get("bookmarks"), dict):
                notes_dict.update(data["bookmarks"])
            if isinstance(data.get("annotations"), dict):
                notes_dict.update(data["annotations"])

            highlights = []
            for bm in notes_dict.values():
                if isinstance(bm, dict) and "text" in bm:
                    texto = bm.get("text", "").strip().replace("\n", " ")
                    if texto:
                        highlights.append(texto)

            koreader_data[safe_title] = {
                "progress": progress,
                "status": status,
                "highlights": highlights,
            }
    except sqlite3.Error as e:
        notify(f"Error leyendo DB: {e}")
    finally:
        conn.close()

    return koreader_data


def process_image(image_path, new_path, book_name):
    if not os.path.exists(new_path):
        try:
            with Image.open(image_path) as img:
                img.save(new_path, "WEBP", quality=100, method=6)
            notify(f"Portada nueva: {book_name}")
        except:
            pass


def find_book_in_vault(book_title):
    for root, dirs, files in os.walk(OBSIDIAN_VAULT):
        if f"{book_title}.md" in files:
            return os.path.join(root, f"{book_title}.md")
    return None


# --- ESTADO ---
def resolve_status(book, old, ko, progress):
    """Devuelve (estado_final, reiniciar_progreso)."""
    if old is None:
        return ko, False

    # Terminado en KOReader: se aplica siempre
    if ko == "finished":
        if old != "finished":
            notify(f"Terminado: {book}")
        return "finished", False

    # Marcado como descartado a mano: se respeta
    if old == "dropped":
        return old, False

    # Estaba terminado y KOReader dice otra cosa: preguntar antes de revertir
    if old == "finished":
        question = (
            f"'{book}' figura como terminado y KOReader indica '{ko}' ({progress}%). "
            "¿Revertir el estado?"
        )
        if ask_yes_no(question):
            notify(f"Revertido a '{ko}': {book}")
            return ko, True
        suffix = "" if sys.stdin.isatty() else " (sin terminal, no se pudo confirmar)"
        notify(f"Se mantiene terminado: {book}{suffix}")
        return "finished", False

    if ko == "reading":
        if old != "reading":
            notify(f"Empezado: {book} ({progress}%)")
        return "reading", False

    # KOReader dice "to read" pero ya estaba en curso: no tocar
    return old or ko, False


# --- HIGHLIGHTS ---
def merge_highlights(body, highlights):
    """Añade solo highlights nuevos a '## Highlights'. Devuelve (cuerpo, nuevos)."""

    def norm(s):
        return re.sub(r"\s+", " ", s).strip().lower()

    normalized_body = norm(body)
    new, seen = [], set()
    for h in highlights:
        key = norm(h)
        if key in normalized_body or key in seen:
            continue
        seen.add(key)
        new.append(h)

    if not new:
        return body, []

    block = "".join(f"> {t}\n\n" for t in new)

    m = re.search(r"^## Highlights[ \t]*$", body, re.MULTILINE)
    if not m:
        prefix = body.rstrip() + "\n\n" if body.strip() else ""
        return f"{prefix}## Highlights\n\n{block}".rstrip() + "\n", new

    start = m.end()
    nxt = re.search(r"^#{1,2} ", body[start:], re.MULTILINE)
    end = start + nxt.start() if nxt else len(body)

    merged = body[:end].rstrip() + "\n\n" + block
    tail = body[end:]
    result = (merged + tail) if tail else merged.rstrip() + "\n"
    return result, new


# --- NOTA ---
def update_or_create_md(book, author, series, series_index, ko_data):
    md_path = find_book_in_vault(book)

    new_progress = ko_data.get("progress", 0)
    ko_status = ko_data.get("status", "to read")
    highlights = ko_data.get("highlights", [])

    frontmatter = {
        "author": author,
        "genre": "",
        "type": "book",
        "status": ko_status,
        "progress": new_progress,
        "series": series,
        "series_index": series_index,
        "cover": f"{book}.webp",
    }

    body_content = ""
    old_status = None
    old_progress = 0

    if md_path:
        with open(md_path, "r", encoding="utf-8") as f:
            content = f.read()

        match = re.match(r"^---\n(.*?)\n---\n(.*)", content, re.DOTALL)
        if match:
            old_yaml = match.group(1)
            rest_of_file = match.group(2)

            for line in old_yaml.split("\n"):
                if ":" not in line:
                    continue
                k, v = line.split(":", 1)
                k, v = k.strip(), v.strip()

                if k in [
                    "book_current_progress",
                    "book_total_length",
                    "ebook_current_progress",
                    "ebook_total_length",
                ]:
                    continue

                if k in ["author", "series", "series_index", "cover"]:
                    continue

                if k == "status":
                    old_status = v
                elif k == "progress":
                    try:
                        old_progress = int(v)
                    except:
                        old_progress = 0
                else:
                    frontmatter[k] = v

            body_content = rest_of_file.lstrip("\n")
    else:
        author_path = os.path.join(OBSIDIAN_VAULT, author)
        os.makedirs(author_path, exist_ok=True)
        md_path = os.path.join(author_path, f"{book}.md")
        notify(f"Nuevo libro: {book} ({author})")

    status, reset_progress = resolve_status(book, old_status, ko_status, new_progress)
    if reset_progress:
        progress = new_progress
    else:
        progress = max(old_progress, new_progress)

    frontmatter["status"] = status
    frontmatter["progress"] = progress

    body_content, new_highlights = merge_highlights(body_content, highlights)
    if new_highlights:
        notify_highlights(book, new_highlights)

    with open(md_path, "w", encoding="utf-8") as f:
        f.write("---\n")
        for k, v in frontmatter.items():
            v = str(v).replace('"', "")
            f.write(f"{k}: {v}\n")
        f.write("---\n\n")
        f.write(body_content)


# --- FLUJO PRINCIPAL ---
notify("Obteniendo datos de KOReader...")
ALL_KOREADER_DATA = get_koreader_data(PATH_DB)

notify("Procesando Calibre...")
for root, dir, files in os.walk(LIBRARY_PATH):
    relative_root = os.path.relpath(root, LIBRARY_PATH)
    if relative_root.startswith(".") or "/" not in relative_root:
        continue

    author = relative_root.split("/")[0].strip()
    book = "Unknown"
    series = "None"
    series_index = 0

    for file in files:
        if "metadata" in file and file.endswith(".opf"):
            with open(os.path.join(root, file), "r", encoding="utf-8") as metadata:
                content = metadata.read()
            t_match = re.search(r"<dc:title>(.*?)</dc:title>", content)
            if t_match:
                book = t_match.group(1).replace("/", "-").replace(":", "-")
            s_match = re.search(r'name="calibre:series" content="(.*?)"', content)
            if s_match:
                series = str(s_match.group(1))
            i_match = re.search(r'name="calibre:series_index" content="(.*?)"', content)
            if i_match:
                series_index = float(i_match.group(1))

    for file in files:
        if "metadata" in file:
            continue

        if "cover" in file:
            old_path = os.path.join(root, file)
            new_path = os.path.join(OBSIDIAN_COVERS, f"{book}.webp")
            process_image(old_path, new_path, book)
            continue

        ext = file.split(".")[-1]
        if ext in valid_ext:
            if book in BOOKS_PROCESSED:
                continue
            BOOKS_PROCESSED.add(book)
            ko_data = ALL_KOREADER_DATA.get(book, {})
            update_or_create_md(book, author, series, series_index, ko_data)

notify("Sincronización completada.")

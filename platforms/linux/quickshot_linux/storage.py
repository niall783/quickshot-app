"""Private, transactional screenshot history and atomic local output."""

from contextlib import closing, contextmanager
from dataclasses import asdict, dataclass
import json
import os
from pathlib import Path
import sqlite3
import stat
import tempfile
import time
import uuid

from .document import Mark

MAX_SELECTION_BYTES = 128 * 1024 * 1024


class HistoryConflict(ValueError):
    """A saved entry was changed or removed by another session."""


def encode_marks(marks):
    return json.dumps([asdict(mark) for mark in marks], allow_nan=False)


@dataclass(frozen=True)
class Record:
    id: str
    created: int
    original: bytes
    marks: tuple[Mark, ...]


def new_record(original):
    return Record(uuid.uuid4().hex, time.time_ns(), original, ())


def history_directory():
    data_home = Path(os.environ.get("XDG_DATA_HOME", ""))
    if not data_home.is_absolute():
        data_home = Path.home() / ".local" / "share"
    return data_home / "quickshot"


class History:
    def __init__(self, directory=None):
        self.directory = Path(directory) if directory is not None else history_directory()
        self.path = self.directory / "history.sqlite3"

    @contextmanager
    def connect(self):
        self.directory.mkdir(mode=0o700, parents=True, exist_ok=True)
        directory = self.directory.lstat()
        if not stat.S_ISDIR(directory.st_mode) or directory.st_uid != os.getuid():
            raise OSError("History directory is unsafe")
        if directory.st_mode & 0o077:
            self.directory.chmod(0o700)
        fd = os.open(self.path, os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
        try:
            file = os.fstat(fd)
            if not stat.S_ISREG(file.st_mode) or file.st_uid != os.getuid() or file.st_nlink != 1:
                raise OSError("History file is unsafe")
            os.fchmod(fd, 0o600)
        finally:
            os.close(fd)
        with closing(sqlite3.connect(self.path, timeout=1)) as db, db:
            db.execute("PRAGMA secure_delete = ON")
            db.execute("""
                CREATE TABLE IF NOT EXISTS screenshots (
                    id TEXT PRIMARY KEY, created INTEGER NOT NULL,
                    original BLOB NOT NULL, marks TEXT NOT NULL
                )
            """)
            yield db

    def save(self, record, previous_marks=None):
        payload = encode_marks(record.marks)
        with self.connect() as db:
            if previous_marks is None:
                db.execute("INSERT INTO screenshots VALUES (?, ?, ?, ?)",
                           (record.id, record.created, record.original, payload))
            elif db.execute(
                "UPDATE screenshots SET marks = ? WHERE id = ? AND marks = ?",
                (payload, record.id, encode_marks(previous_marks)),
            ).rowcount != 1:
                raise HistoryConflict("Saved screenshot has changed")

    def list(self):
        with self.connect() as db:
            return db.execute("SELECT id, created FROM screenshots ORDER BY created DESC, id DESC").fetchall()

    def load(self, record_id):
        return self.load_many([record_id])[0]

    def load_many(self, record_ids):
        records = []
        total_bytes = 0
        with self.connect() as db:
            db.execute("BEGIN")
            for record_id in record_ids:
                size = db.execute(
                    "SELECT length(original) FROM screenshots WHERE id = ?", (record_id,)
                ).fetchone()
                if size is None:
                    raise ValueError("Screenshot is missing")
                total_bytes += size[0]
                if total_bytes > MAX_SELECTION_BYTES:
                    raise ValueError("Selected images are too large")
                row = db.execute(
                    "SELECT id, created, original, marks FROM screenshots WHERE id = ?", (record_id,)
                ).fetchone()
                items = json.loads(row[3])
                if not isinstance(items, list):
                    raise ValueError("Invalid annotation list")
                marks = tuple(
                    Mark(**{**item, "start": tuple(item["start"]), "end": tuple(item["end"])})
                    for item in items
                )
                records.append(Record(*row[:3], marks))
        return records

    def delete(self, record_ids):
        with self.connect() as db:
            db.executemany("DELETE FROM screenshots WHERE id = ?", [(value,) for value in record_ids])


def write_atomic(path, data):
    path = Path(path)
    fd, temporary = tempfile.mkstemp(prefix=".quickshot-", dir=path.parent)
    try:
        with os.fdopen(fd, "wb") as file:
            file.write(data)
            file.flush()
            os.fsync(file.fileno())
        os.replace(temporary, path)
    finally:
        Path(temporary).unlink(missing_ok=True)

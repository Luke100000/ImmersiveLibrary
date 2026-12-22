import asyncio
import os
import sqlite3

from databases import Database
from dotenv import load_dotenv


class Connection(sqlite3.Connection):
    def __init__(self, *args, **kwargs):
        super().__init__(*args, **kwargs)

        self.execute("pragma journal_mode = DELETE")
        self.execute("pragma synchronous = FULL")
        self.execute("pragma journal_size_limit = 67108864")
        self.execute("pragma mmap_size = 0")
        self.execute("pragma cache_size = 2000")
        self.execute("pragma busy_timeout = 30000")
        self.execute("pragma foreign_keys = ON")


LOCK_RETRIES = 3


def retry_locked(method):
    async def wrapper(*args, **kwargs):
        for attempt in range(LOCK_RETRIES):
            try:
                return await method(*args, **kwargs)
            except sqlite3.OperationalError as error:
                if "locked" not in str(error) or attempt == LOCK_RETRIES - 1:
                    raise
                await asyncio.sleep(0.1 * 2**attempt)
        return None

    return wrapper


class RetryingDatabase(Database):
    execute = retry_locked(Database.execute)
    fetch_all = retry_locked(Database.fetch_all)
    fetch_one = retry_locked(Database.fetch_one)
    fetch_val = retry_locked(Database.fetch_val)


load_dotenv()

database = RetryingDatabase(
    os.getenv("DATABASE_URL", "sqlite:///data/database.db"), factory=Connection
)

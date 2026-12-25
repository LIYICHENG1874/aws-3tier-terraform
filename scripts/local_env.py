"""Generate local-only sample credentials without overwriting an existing setup."""
import os
import secrets
from pathlib import Path

env = Path(__file__).resolve().parents[1] / ".env"
if env.exists():
    raise SystemExit("Keeping existing .env. Use its employee and operator passwords.")
with os.fdopen(os.open(env, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "w") as out:
    for key in ("DB_PASSWORD", "JWT_SECRET", "EMPLOYEE_PASSWORD", "OPERATOR_PASSWORD"):
        print(f"{key}={secrets.token_hex(32 if key == 'JWT_SECRET' else 12)}", file=out)
print("Created .env. See EMPLOYEE_PASSWORD and OPERATOR_PASSWORD for local sign-in.")

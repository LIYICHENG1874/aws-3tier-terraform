"""No OIDC, network or AWS CLI invocation is needed for these guard tests."""
import os
import subprocess
from pathlib import Path

script = Path(__file__).with_name("lab.sh")
default = dict(ACCOUNT="123456789012", AWS_REGION="ap-northeast-1", CAPACITY="1",
               CONFIRMATION="", OPERATION="plan", EXISTING_DIGEST="")


def check(success, **args):
    result = subprocess.run(["bash", str(script), "check"], env={**os.environ, **default, **args},
                            capture_output=True)
    if (result.returncode == 0) != success:
        raise SystemExit(f"Input check failed for {args}")


check(True)
check(True, OPERATION="deploy", CONFIRMATION="DEPLOY opsdesk-lab", CAPACITY="2")
check(True, OPERATION="destroy", CONFIRMATION="DESTROY opsdesk-lab")
check(False, OPERATION="destroy")
check(False, OPERATION="deploy")
check(False, OPERATION="destroy", CONFIRMATION="DEPLOY opsdesk-lab")
check(False, CAPACITY="20")
check(False, EXISTING_DIGEST="../bad")
check(False, ACCOUNT="")
print("9 manual input checks passed")

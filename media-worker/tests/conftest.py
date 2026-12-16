import sys
from pathlib import Path

# Allow running `pytest media-worker/tests` from the repo root
# without installing the package into the virtualenv.
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import importlib.util
from pathlib import Path

path = Path(__file__).resolve().parents[1] / "scripts/check_release_version.py"
spec = importlib.util.spec_from_file_location("release_version", path)
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)
for proposed, current in [("1.4.8", "v1.3.5"), ("v1.4.10", "v1.4.9"), ("2.0.0", "v1.99.99")]:
    module.require_newer(proposed, current)
for proposed, current in [("1.4.7", "v1.4.8"), ("1.4.8", "v1.4.8"), ("1.4.8", "latest"), ("bad", "v1.4.8")]:
    try:
        module.require_newer(proposed, current)
    except ValueError:
        continue
    raise AssertionError("A stale or ambiguous release was allowed to replace the feed")
print("PASS: numeric version ordering and stale workflow reruns")

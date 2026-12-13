"""Run only the quit and close routes in the mymd acceptance matrix."""
from mymd_safety import main

if __name__ == "__main__":
    raise SystemExit(main(quit_only=True))

A simple Text base poker game!

## Starting the game

Run the local start script for your shell from the project directory:

```bash
./start-local.sh
```

```bat
start-local.bat
```

```powershell
.\start-local.ps1
```

Or run via Docker:

```bash
./start-with-docker.sh
```

```bat
start-with-docker.bat
```

```powershell
.\start-with-docker.ps1
```

Or manually using the Docker CLI:

```bash
# Build the Docker image (if not already built)
docker build -t text-poker-game .

# Run the game interactively
docker run -it --rm text-poker-game
```

## Tests

The test suite contains 23 pytest tests:

- `tests/test_poker_engine.py` (21 tests): hand evaluation and comparison,
  dealing cards, betting, blinds, pot payouts, bot decisions, dealer rotation,
  action logging, and active-player tracking.
- `tests/test_text_display.py` (2 tests): plain-text card formatting and
  terminal output without graphical formatting or ANSI escape codes.

Install test dependencies and run the tests:

```bash
pip install -r requirements.txt
python -m pytest -q
```

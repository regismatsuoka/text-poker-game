# Thunder Poker Service: Architecture & Transformation Plan
**From Monolithic Console App to Headless Poker Engine Service with HTML5/cardsJS SPA Client**

*Document Status: Draft for Review and Refinement*  
*Target Output File: `thunder-poker-service.md`*

---

## 1. Executive Summary & Vision

### Current State
`text-poker-game` is currently a monolithic Python 3 console application. Game logic (`poker_game/engine.py`), text presentation (`poker_game/display.py`), and the interactive game loop (`poker_game/__main__.py`) run in a single process bound to standard input/output (`sys.stdin` / `sys.stdout`). The user interacts via text prompts, and game state is kept in local memory during the lifetime of the console session.

### Target State
Transform the project into a **client-server architecture**:
1. **Headless Poker Engine & Service (FastAPI):**
   - Retains the core rules, deck management, hand evaluation, and bot logic of `poker_game/engine.py`.
   - Refactors the blocking game loop into an event-driven, turn-based state machine.
   - Exposes RESTful HTTP endpoints (and optional WebSockets) running on configurable `IP:port` (with full CORS support for decoupled frontends).
   - Provides an endpoint `POST /playgame` (and session endpoints) to create, manage, and play Texas Hold'em game sessions against AI bots.
   - Enforces game integrity and **"Fog of War"**: hidden hole cards of opponents and undealt deck cards are never leaked to the client until showdown.
2. **HTML5 SPA Client (Single Page Application):**
   - Served directly by FastAPI or standalone as static web assets (`index.html`, `app.js`, `style.css`).
   - **Connection Screen First:** Boots by prompting the user for the server host (`IP:port` or URL), tests connectivity (`/health`), and remembers it in `localStorage`.
   - Visually renders the poker table, chips, pot, dealer button, and action controls once a session is started via `POST /playgame`.
   - Integrates **cardsJS** (`http://richardschneider.github.io/cardsJS/`) with SVG vector cards to display player hands (fans/horizontal layouts) and community cards (Flop, Turn, River).
   - Provides responsive betting controls (Check, Call, Raise slider, Fold) and visual showdown announcements.

---

## 2. High-Level System Architecture

```
+-------------------------------------------------------------------------+
|                         HTML5 / CSS3 / JS SPA Client                    |
|                                                                         |
|  +-------------------------------------------------------------------+  |
|  | [1] Server Host Connection Dialog (IP:Port prompt, health test)   |  |
|  +-------------------------------------------------------------------+  |
|  | [2] Game Setup Dialog (Name, Bot Count, Chips, Blinds)            |  |
|  +-------------------------------------------------------------------+  |
|  | [3] Live Table & Engine View:                                     |  |
|  |   +--------------------+  +--------------------+  +------------+  |  |
|  |   | Poker Table UI     |  | cardsJS (SVG)      |  | Action Bar |  |  |
|  |   | - Seat Layout      |  | - Hero Hole Fan    |  | - Check    |  |  |
|  |   | - Community Board  |  | - Community Cards  |  | - Call     |  |  |
|  |   | - Chip & Pot View  |  | - Bot Backs/Reveal |  | - Bet/Raise|  |  |
|  |   +--------------------+  +--------------------+  +------------+  |  |
|  +-------------------------------------------------------------------+  |
|                               |                                         |
|                  HTTP REST / JSON (or WebSockets)                       |
+-------------------------------|-----------------------------------------+
                                |
                                v
+-------------------------------------------------------------------------+
|                  FastAPI Backend Service (IP:Port)                      |
|                                                                         |
|  +-------------------------------------------------------------------+  |
|  | API Router (`/health`, `/playgame`, `/api/v1/sessions/...`)        |  |
|  +-------------------------------------------------------------------+  |
|  | CORS Middleware (Permits connections from any SPA client origin)  |  |
|  +-------------------------------------------------------------------+  |
|  | Session Manager (In-Memory session cache with UUIDs & timeouts)   |  |
|  +-------------------------------------------------------------------+  |
|  | Game State Machine Adapter (`PokerSession`)                        |  |
|  | - Turn Management & Action Validation                             |  |
|  | - Bot Turn Auto-Execution (with optional animated delays)         |  |
|  | - State Masking / Fog-of-War Serializer (prevents cheating)       |  |
|  +-------------------------------------------------------------------+  |
|  | Core Poker Engine (`poker_game/engine.py`)                         |  |
|  | - Deck, Hand Evaluator, Pot Tracking, Bot Decision AI            |  |
|  +-------------------------------------------------------------------+  |
+-------------------------------------------------------------------------+
```

---

## 3. Core Engine Evolution: From Blocking Loop to State Machine

### The Architectural Challenge
In `poker_game/__main__.py`, the game currently executes a synchronous loop:
```python
def run_street(game, street_name, human_index):
    game.begin_betting_round()
    game.run_betting_round(human_index, get_human_action)
```
Where `run_betting_round` uses `input()` to block until the terminal user types an action.

### The Solution: Event-Driven `PokerSession` State Machine
We introduce a session wrapper class (`PokerSession`) that models poker as an asynchronous discrete-state machine.

#### Hand Phases / Street Enum
- `NOT_STARTED`: Game created, awaiting first hand deal.
- `PRE_FLOP`: Blinds posted, hole cards dealt, pre-flop betting active.
- `FLOP`: Flop (3 cards) dealt, flop betting active.
- `TURN`: Turn (1 card) dealt, turn betting active.
- `RIVER`: River (1 card) dealt, river betting active.
- `SHOWDOWN`: Hands revealed, winner evaluated and pot awarded.
- `HAND_COMPLETE`: Hand is over, waiting for user to trigger next hand.
- `GAME_OVER`: Human is eliminated or has won all chips.

#### Turn Progression Logic
1. When it is the **Human's Turn**:
   - The state machine halts and yields state `waiting_for_action = True`.
   - Returns valid options (`can_check`, `can_call`, `call_amount`, `min_raise`, `max_raise`, `can_fold`).
2. When the Human submits an action (`POST /action`):
   - Validates the action against rules and chips.
   - Applies the action to the engine.
   - If more players remain in this street, loops through bot players, invoking `game._bot_action()`.
   - If the street concludes (all active players have matched bet or folded):
     - If only 1 player remains: advances directly to `_finish_hand()`.
     - Else: deals next street (Flop/Turn/River) and resets round bets.
     - Loops until it either hits the Human's turn again, or hits Showdown/Hand Completion.

#### Fog of War (Anti-Cheat Security)
When generating the API response for the client:
- **Hero Player:** `hole_cards` are visible (e.g., `["As", "Kh"]`).
- **Bot Players:** `hole_cards` are replaced with `["??", "??"]` during active betting.
- **Showdown:** If showdown is reached, all active bot hole cards and their evaluated hand ranks are revealed.
- **Deck:** Remaining cards in the deck are never serialized in API responses.

---

## 4. API Specification & Design

### Base Endpoints

#### 1. Start / Create New Game Session
- **Endpoint:** `POST /playgame` (also aliased at `POST /api/v1/sessions`)
- **Description:** Initializes a new poker game session with the human player and configured bots.
- **Request Body (JSON):**
  ```json
  {
    "player_name": "Thunder",
    "starting_chips": 1000,
    "num_bots": 3,
    "small_blind": 10,
    "big_blind": 20
  }
  ```
- **Response (200 OK):**
  ```json
  {
    "session_id": "c9bf9e57-1685-4c89-bafb-ff5af830be8a",
    "hand_number": 1,
    "phase": "PRE_FLOP",
    "dealer_seat": 0,
    "small_blind": 10,
    "big_blind": 20,
    "pot": 30,
    "current_bet": 20,
    "community_cards": [],
    "players": [
      {
        "seat": 0,
        "name": "Thunder",
        "chips": 990,
        "bet": 10,
        "folded": false,
        "is_human": true,
        "is_dealer": true,
        "hole_cards": ["Ah", "Kd"]
      },
      {
        "seat": 1,
        "name": "Bot Ace",
        "chips": 980,
        "bet": 20,
        "folded": false,
        "is_human": false,
        "is_dealer": false,
        "hole_cards": ["??", "??"]
      },
      {
        "seat": 2,
        "name": "Bot King",
        "chips": 1000,
        "bet": 0,
        "folded": false,
        "is_human": false,
        "is_dealer": false,
        "hole_cards": ["??", "??"]
      }
    ],
    "current_turn": {
      "seat": 2,
      "name": "Bot King",
      "is_human": false
    },
    "action_log": [
      "Thunder posts small blind (10)",
      "Bot Ace posts big blind (20)"
    ],
    "valid_actions": null
  }
  ```
  *(Note: if bots act first, the server can advance to the human's turn automatically or return the exact state where human input is required).*

#### 2. Get Current Game State
- **Endpoint:** `GET /api/v1/sessions/{session_id}`
- **Description:** Fetches the current table snapshot for the session.

#### 3. Submit Player Action
- **Endpoint:** `POST /api/v1/sessions/{session_id}/action`
- **Description:** Submit human player's choice during their turn.
- **Request Body (JSON):**
  ```json
  {
    "action": "call" // "check" | "call" | "raise" | "fold"
    // "amount": 40  // Required only when action == "raise"
  }
  ```
- **Response (200 OK):**
  Updated game state. Contains all subsequent bot actions logged, next street community cards dealt if street finished, or showdown result if hand ended.

#### 4. Deal Next Hand
- **Endpoint:** `POST /api/v1/sessions/{session_id}/next-hand`
- **Description:** Once a hand finishes (`phase == "HAND_COMPLETE"`), rotates dealer, clears board, posts blinds, and deals new cards.

#### 5. Reset / End Session
- **Endpoint:** `DELETE /api/v1/sessions/{session_id}`
- **Description:** Cleans up session from memory.

#### 6. Health & Meta
- **Endpoint:** `GET /health` or `GET /api/v1/health`
- **Description:** Service heartbeat and version check.

---

## 5. Frontend Architecture: Single Page Application with cardsJS

### 5.1 Initial Connection & Server Host Selection Flow
When the SPA client boots (whether served directly from FastAPI, hosted on another static server, or opened standalone), it ensures connectivity before proceeding:

1. **Server Host Prompt Dialog (First Screen):**
   - **Input Field:** Prompt for Server Host `IP:port` (e.g. `127.0.0.1:8000`, `192.168.1.150:8000`, or `http://remote-server:8000`).
   - **Smart Defaults:**
     - Checks `localStorage.getItem("thunder_poker_server_url")` for the last successful connection.
     - If not found and served via HTTP/HTTPS, auto-fills `window.location.origin`.
     - Otherwise defaults placeholder to `http://localhost:8000`.
     - Automatically prepends `http://` if the user enters only `IP:port`.
   - **"Connect" Action:**
     - Sends a lightweight `GET {serverUrl}/health` check.
     - Displays connection state:
       - 🟡 *Connecting...*
       - 🟢 *Connected (Service online: v1.0.0, response time: 24ms)*
       - 🔴 *Failed to reach server (Check IP:port and ensure CORS is enabled)*
     - On successful connection, saves URL to `localStorage` and smoothly slides to the **Game Setup** view.

2. **Game Setup & Session Initialization:**
   - Input fields:
     - Player Name (default: `"Player"`)
     - Number of Bots (1 to 5 slider/stepper, default: `3`)
     - Starting Chips (default: `1000`)
     - Small / Big Blind (defaults: `10 / 20`)
   - **"Play Game" Button:**
     - Executes `POST {serverUrl}/playgame` with configured parameters.
     - Receives `session_id` and initial game state.
     - Dismisses modal and renders the live poker table.

3. **Persistent Server Switcher Toolbar:**
   - Small status pill in the top corner of the poker table showing connection status (e.g., `🟢 127.0.0.1:8000`).
   - Clicking allows the user to disconnect, reconfigure the server host, or start a new game session at any time.

### 5.2 cardsJS Integration Overview
**cardsJS** (`http://richardschneider.github.io/cardsJS/`) renders SVG playing cards dynamically using CSS 3D transforms, compact hand flows, and fan layouts.

#### Card Code Mapping
The backend engine uses 2-character strings:
- Ranks: `2`, `3`, `4`, `5`, `6`, `7`, `8`, `9`, `T`, `J`, `Q`, `K`, `A`
- Suits: `s`, `h`, `d`, `c` (lowercase)
- Hidden: `??`

cardsJS uses SVG files in `/cards/` directory:
- Files: `{RANK}{SUIT}.svg` where:
  - Ranks: `2` through `9`, `10` (replaces `T`), `J`, `Q`, `K`, `A`
  - Suits: `S`, `H`, `D`, `C` (uppercase)
  - Card Back: `blue_back.svg` or `red_back.svg`

**JavaScript Mapper Helper (`client/js/cards-adapter.js`):**
```javascript
function toCardsJsCode(engineCard) {
  if (!engineCard || engineCard === '??') {
    return 'blue_back';
  }
  let rank = engineCard.slice(0, -1);
  let suit = engineCard.slice(-1).toUpperCase();
  if (rank === 'T') rank = '10';
  return `${rank}${suit}`;
}

function renderCardImg(engineCard) {
  const code = toCardsJsCode(engineCard);
  return `<img class="card" src="cards/${code}.svg" alt="${engineCard}">`;
}
```

### 5.3 Table Layout & UI Design
The SPA features an authentic, modern casino-style interface:
1. **Felt Poker Table (Green Oval / Capsule):**
   - Centered on screen, responsive to desktop, tablet, and mobile.
   - Community Cards Zone: 5 card slots for Flop 1-3, Turn, River.
   - Pot and Street Info: Central chip rack, pot size badge, current highest bet.
2. **Player Seats:**
   - Oval radial positioning (seats 0 to 5).
   - Bottom seat: **Hero (Human Player)**.
     - Displays two large cards rendered using `cardsJS` fan layout (`<div class="hand active-hand">`).
     - Badge with player name, chip count, current bet, dealer ("D") button.
   - Perimeter seats: **Bots (1 to 5 opponents)**.
     - Bot avatar, name, chip count, status (Thinking, Folded, Called, Raised).
     - Two face-down cards (`cards/blue_back.svg`) when in the hand, dimmed when folded.
     - Revealed cards at Showdown.
3. **Action Deck (Player Control Bar):**
   - Located conveniently at bottom center.
   - Dynamic buttons automatically enabled/disabled according to `valid_actions`:
     - **Fold** (Red button)
     - **Check** (Green button, active if `call_amount == 0`)
     - **Call [Amount]** (Green button, active if `call_amount > 0`)
     - **Raise [Slider + Input]** (Gold/Orange button, min-raise to max all-in)
4. **Action History & Announcement Ticker:**
   - Collapsible live log showing dealer blinds, checks, raises, and winner celebrations.
5. **Showdown Modal / Banner:**
   - Overlays winning hand combination (e.g., *"Thunder wins 480 chips with Full House, Aces full of Kings!"*).
   - Button: **"Deal Next Hand"** or keyboard shortcut (`Space` / `Enter`).

---

## 6. Project Directory Structure Transformation

Here is the planned structural organization of the repository:

```
text-poker-game/
├── thunder-poker-service.md       # This comprehensive specification
├── poker_game/                   # Core Poker Game Package
│   ├── __init__.py
│   ├── __main__.py               # Retains CLI console mode for backward compatibility
│   ├── engine.py                 # Core engine (Deck, PokerGame, evaluate_hand)
│   ├── display.py                # Terminal text display helpers
│   └── state_machine.py          # NEW: Turn-based Session & Event State Machine
│
├── poker_service/                # NEW: FastAPI Web Backend
│   ├── __init__.py
│   ├── app.py                    # FastAPI application instance & lifespan
│   ├── config.py                 # Host, Port, CORS, Session TTL configuration
│   ├── models.py                 # Pydantic v2 schemas (requests, responses, views)
│   ├── session_manager.py        # In-memory session store & garbage collection
│   ├── routes/
│   │   ├── __init__.py
│   │   ├── game_routes.py        # /playgame, /api/v1/sessions/...
│   │   └── health_routes.py      # /health
│   └── static/                   # SPA HTML5 Assets served by FastAPI
│       ├── index.html            # Main Single Page Application interface
│       ├── css/
│       │   ├── cards.css         # cardsJS styling
│       │   └── table.css         # Casino poker table and responsive styles
│       ├── js/
│       │   ├── jquery.min.js     # jQuery required by cardsJS
│       │   ├── cards.min.js      # cardsJS library
│       │   ├── cards-adapter.js  # Card mapping & rendering helpers
│       │   └── app.js            # SPA state controller, API fetch, event handler
│       └── cards/                # Complete SVG card assets (AS.svg, 10H.svg, blue_back.svg, etc.)
│
├── tests/
│   ├── test_poker_engine.py      # Existing engine unit tests
│   ├── test_text_display.py      # Existing CLI text display tests
│   ├── test_state_machine.py     # NEW: State machine & turn resolution tests
│   └── test_api_service.py       # NEW: FastAPI test client integration tests
│
├── Dockerfile                    # Updated: runs FastAPI with uvicorn on port 8000
├── docker-compose.yml            # NEW: Optional local orchestration
├── requirements.txt              # Updated: fastapi, uvicorn, pydantic, httpx, pytest
├── start-local.bat               # Updated: starts FastAPI service & opens browser
├── start-local.ps1
├── start-local.sh
├── start-with-docker.bat         # Updated: runs container exposing port 8000
├── start-with-docker.ps1
└── start-with-docker.sh
```

---

## 7. Phased Implementation Roadmap

### Phase 1: Engine Refactoring & State Machine (`poker_game/state_machine.py`)
- Extract turn-based logic from the console-coupled `run_betting_round`.
- Implement `PokerSession` managing:
  - Phase transitions (`PRE_FLOP` -> `FLOP` -> `TURN` -> `RIVER` -> `SHOWDOWN`).
  - Action verification (`check`, `call`, `raise`, `fold`).
  - Bot execution step runner (`execute_until_human_turn_or_end()`).
  - Safe serialization method (`to_dict(viewer_seat=0)`), masking bot hole cards until showdown.
- Add test coverage in `tests/test_state_machine.py`.

### Phase 2: FastAPI Backend Service (`poker_service/`)
- Define Pydantic request and response schemas in `models.py`.
- Implement `SessionManager` in `session_manager.py` with thread-safe session tracking.
- Build API routes in `game_routes.py`:
  - `POST /playgame`
  - `GET /api/v1/sessions/{id}`
  - `POST /api/v1/sessions/{id}/action`
  - `POST /api/v1/sessions/{id}/next-hand`
- Mount static files directory (`/static` -> `poker_service/static`) and root redirect to `index.html`.
- Add integration tests using `pytest` and `fastapi.testclient.TestClient`.

### Phase 3: SPA HTML5 Client with cardsJS
- Set up cardsJS files:
  - Vendor `cards.min.js`, `cards.css`, and full set of vector SVGs into `poker_service/static/cards/`.
- Build the Connection & Setup Modals:
  - Server host (`IP:port`) prompt dialog with `/health` connectivity test and latency indicator.
  - Player profile and game rules setup form (name, bot count, chips, blinds).
  - Persistence of target server URL in browser `localStorage`.
- Build the HTML5 poker table UI:
  - Green felt table, dealer button, pot stack, seats for 2 to 6 players.
  - Interactive Action Panel (Check/Call, Bet/Raise with range slider, Fold).
- Build `app.js`:
  - Connection manager testing `GET {host}/health`.
  - `startNewGame(host, playerName, botCount)` calling `POST {host}/playgame`.
  - `renderState(gameState)` mapping cards to cardsJS `div.hand` containers.
  - `sendAction(action, amount)` to trigger next game step.
  - Visual animations for dealing, chips, and showdown results.

### Phase 4: Containerization, Scripts & Backward Compatibility
- Ensure existing console CLI still works seamlessly via `python -m poker_game`.
- Provide service runner via `python -m poker_service` or `uvicorn poker_service.app:app`.
- Update `Dockerfile` to expose port 8000 and run Uvicorn.
- Update start scripts (`start-local.*` and `start-with-docker.*`) to launch the web server and print access URL (`http://localhost:8000`).

---

## 8. Technology Stack & Dependencies

| Layer | Technology | Justification |
| :--- | :--- | :--- |
| **Backend Framework** | **FastAPI** (Python 3.10+) | High performance, automatic OpenAPI documentation, clean Pydantic integration, asynchronous capabilities. |
| **ASGI Server** | **Uvicorn** | Standard, production-grade ASGI web server for FastAPI. |
| **Data Validation** | **Pydantic v2** | Strict typing, serialization, and automatic schema generation. |
| **Frontend UI** | **HTML5 / CSS3 / Vanilla ES6** | Zero build step (no node_modules/webpack required), instantly runnable, served directly by FastAPI. |
| **Card Graphics** | **cardsJS** + Vector SVG | High-fidelity Scalable Vector Graphics, responsive card fans, 3D rotations, compact hand layouts. |
| **Testing** | **pytest**, **httpx** | Fast unit and API integration testing. |
| **Containerization** | **Docker** (Alpine/Slim Python) | Single lightweight container for both API and static web app. |

---

## 9. Verification & Quality Assurance Strategy

1. **Automated Unit Testing (`pytest`):**
   - Retain all 23 existing tests in `tests/test_poker_engine.py` and `tests/test_text_display.py`.
   - Add unit tests for `PokerSession` state machine:
     - Pre-flop blinds posting and initial deal.
     - Accurate turn order and skipping folded players.
     - Street transitions (dealing Flop when pre-flop betting ends).
     - Showdown hand scoring and pot award.
2. **Automated API Testing (`httpx` / `TestClient`):**
   - Test `POST /playgame` creating new session with unique ID.
   - Test `POST /action` rejecting invalid moves (e.g. checking when facing a raise).
   - Test Anti-Cheat: verify that bot hole cards in JSON response are `"??"` before showdown and actual cards after showdown.
   - Test `POST /next-hand` rotating dealer and clearing pot.
3. **End-to-End Browser Testing:**
   - Launch local service on `http://127.0.0.1:8000`.
   - Start game with 3 bots.
   - Verify cardsJS SVG assets render without 404s.
   - Play complete hands (Check, Bet, Fold, Showdown) verifying chip totals and UI updates.

---

## 10. Questions & Options for Refinement

Before executing the implementation, here are key design decisions to review and refine:

1. **Single-Player vs. Multi-Human Multiplayer:**
   - *Current plan:* Single human player at `seat 0` playing against 1 to 5 AI bots. (Fits existing engine directly).
   - *Alternative:* Multi-player rooms where multiple browsers connect to the same `session_id` using WebSockets.
2. **cardsJS Asset Sourcing:**
   - *Option A (Recommended):* Vendor the SVG assets directly in the repository (`poker_service/static/cards/`). Ensures the application is 100% functional offline and inside isolated Docker environments.
   - *Option B:* Load SVG cards from CDN (`https://unpkg.com/cardsJS/...`).
3. **Real-time UX Experience (Instant vs. Stepped Bot Actions):**
   - *Option A (Fast REST):* When the player acts, all intermediate bot moves are processed instantly until the next human turn or showdown.
   - *Option B (Turn Animations / Delays):* The backend or frontend adds a small delay (e.g. 500ms) per bot action so the user can watch the bots "think" and place bets one by one.

---
*Ready for user review and refinement.*

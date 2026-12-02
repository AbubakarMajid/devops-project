# Design Document

## Overview

The Poll & Quick Vote Application is a two-process, single-host web application. A Node.js/Express API server (port 5000) owns all business logic and MongoDB persistence. A second minimal Express static server (port 3000) serves the HTML/CSS/JS frontend. The two processes are independent; the browser communicates with the API directly over `localhost:5000`. There is no shared state between servers, no authentication, and no session layer.

---

## Architecture

```
Browser
  │
  ├─ GET  http://localhost:3000/*          → Frontend Static Server (Express, port 3000)
  │        serves index.html, poll.html, CSS, JS
  │
  └─ REST  http://localhost:5000/api/*     → Backend API Server (Express, port 5000)
                                                │
                                           MongoDB (mongoose)
                                           polls collection (TTL-indexed)
```

### Process layout

```
project/
├── backend/
│   ├── src/
│   │   ├── server.js          # Express app entry point
│   │   ├── routes/
│   │   │   └── polls.js       # All /api/polls routes
│   │   ├── models/
│   │   │   └── Poll.js        # Mongoose PollModel
│   │   ├── helpers/
│   │   │   └── pollResults.js # calculatePollResults() pure helper
│   │   └── validators/
│   │       └── pollValidator.js # Input validation helpers
│   ├── tests/
│   │   ├── pollResults.test.js
│   │   ├── pollValidator.test.js
│   │   └── routes.test.js
│   ├── .env.example
│   ├── .eslintrc.js
│   ├── .prettierrc
│   └── package.json
│
└── frontend/
    ├── src/
    │   ├── server.js          # Static Express server
    │   ├── public/
    │   │   ├── index.html     # Create Poll page
    │   │   ├── poll.html      # Vote & Results page
    │   │   ├── css/
    │   │   │   └── styles.css
    │   │   └── js/
    │   │       ├── create.js  # Create Poll page logic
    │   │       └── vote.js    # Vote & Results page logic
    │   └── config.js          # API_BASE_URL config
    ├── .env.example
    ├── .eslintrc.js
    ├── .prettierrc
    └── package.json
```

---

## Data Models

### Poll Document (MongoDB)

```javascript
{
  _id:        ObjectId,          // MongoDB auto-generated
  slug:       String,            // 6–8 URL-safe chars, unique, indexed
  question:   String,            // trimmed, 3–200 chars
  options: [
    {
      _id:    ObjectId,          // Mongoose subdocument ID (used as optionId)
      text:   String,            // trimmed, non-empty
      votes:  Number             // integer, default 0
    }
  ],
  totalVotes: Number,            // integer, default 0
  createdAt:  Date,              // set by Mongoose timestamps
  updatedAt:  Date,              // set by Mongoose timestamps
  expiresAt:  Date               // TTL field; MongoDB deletes doc when reached
}
```

### Mongoose Schema

```javascript
const optionSchema = new mongoose.Schema({
  text:  { type: String, required: true },
  votes: { type: Number, default: 0, min: 0 }
});

const pollSchema = new mongoose.Schema(
  {
    slug:       { type: String, required: true, unique: true, index: true },
    question:   { type: String, required: true },
    options:    { type: [optionSchema], required: true },
    totalVotes: { type: Number, default: 0, min: 0 },
    expiresAt:  { type: Date, required: true, index: { expireAfterSeconds: 0 } }
  },
  { timestamps: true }
);
```

The `expiresAt` field carries `{ expireAfterSeconds: 0 }` — MongoDB deletes the document as soon as `expiresAt` is in the past, within the TTL monitor's ~60-second scan cycle.

---

## Components and Interfaces

### 1. PollModel (`backend/src/models/Poll.js`)

Wraps the Mongoose schema above. Exposes the standard Mongoose model API. No custom methods — all business logic lives in helpers and route handlers.

### 2. `calculatePollResults(poll)` (`backend/src/helpers/pollResults.js`)

A **pure function** that takes a plain poll object and returns an enriched representation with per-option percentages.

```javascript
/**
 * @param {Object} poll - Plain poll object with options[] and totalVotes
 * @returns {Object} - Poll with options enriched by a `percentage` field
 */
function calculatePollResults(poll) {
  const enrichedOptions = poll.options.map((option) => ({
    _id:        option._id,
    text:       option.text,
    votes:      option.votes,
    percentage: poll.totalVotes > 0
      ? Math.round((option.votes / poll.totalVotes) * 100 * 100) / 100
      : 0.00
  }));
  return { ...poll, options: enrichedOptions };
}
```

**Contract:**
- When `totalVotes > 0`: `percentage = round((votes / totalVotes) * 100, 2)`
- When `totalVotes === 0`: `percentage = 0.00`
- The function does not mutate its input.
- The function does not perform I/O.

### 3. Payload Validator (`backend/src/validators/pollValidator.js`)

A collection of pure validation functions used by route handlers.

```javascript
/**
 * Validates a create-poll payload.
 * @param {Object} body - Request body { question, options }
 * @returns {{ valid: boolean, errors: string[] }}
 */
function validateCreatePoll(body) { ... }

/**
 * Validates a vote payload.
 * @param {Object} body - Request body { optionId?, optionIndex? }
 * @param {number} optionsLength - Number of options on the target poll
 * @returns {{ valid: boolean, errors: string[] }}
 */
function validateVote(body, optionsLength) { ... }
```

**`validateCreatePoll` rules:**
1. Trim `question`; reject if trimmed length < 3 or > 200.
2. Reject if `options` is not an array, has fewer than 2 elements, or more than 6.
3. Reject if any option string is empty after trimming.

**`validateVote` rules:**
1. Reject if neither `optionId` nor `optionIndex` is present.
2. If `optionIndex` is present, reject if `< 0` or `>= optionsLength`.

### 4. Slug Generator (`backend/src/helpers/slugGenerator.js`)

```javascript
const ALPHABET = 'abcdefghijklmnopqrstuvwxyz0123456789';
const LENGTH_MIN = 6;
const LENGTH_MAX = 8;

/**
 * Generates a random URL-safe slug between 6 and 8 characters.
 * Uniqueness is enforced by the caller (DB unique index + retry loop).
 */
function generateSlug() { ... }
```

The route handler retries slug generation on a MongoDB duplicate-key error (code 11000) up to a small fixed limit (e.g., 5 attempts) before returning HTTP 500.

### 5. Route Handlers (`backend/src/routes/polls.js`)

| Method | Path | Handler summary |
|--------|------|-----------------|
| `POST` | `/api/polls` | Validate → generate slug → set `expiresAt` → save → return 201 |
| `GET`  | `/api/polls` | List polls sorted by `createdAt` desc, project summary fields only |
| `GET`  | `/api/polls/:slug` | Find by slug → 404 if missing → calculatePollResults → return 200 |
| `POST` | `/api/polls/:slug/vote` | Find poll → validate vote payload → `$inc` atomically → calculatePollResults → return 200 |
| `GET`  | `/health` | Return DB connection state |

**Vote atomic update pattern:**

```javascript
// Vote by optionIndex
const updated = await PollModel.findOneAndUpdate(
  { slug },
  {
    $inc: {
      [`options.${optionIndex}.votes`]: 1,
      totalVotes: 1
    }
  },
  { new: true }
);

// Vote by optionId
const updated = await PollModel.findOneAndUpdate(
  { slug, 'options._id': optionId },
  {
    $inc: {
      'options.$.votes': 1,
      totalVotes: 1
    }
  },
  { new: true }
);
```

`findOneAndUpdate` with `{ new: true }` returns the already-updated document in a single round-trip, satisfying the atomicity requirement.

### 6. Frontend Static Server (`frontend/src/server.js`)

A minimal Express application:
- Serves `frontend/src/public/` as static files.
- Handles `GET /poll/:slug` by serving `poll.html` (client-side routing via URL extraction).
- Exposes `GET /health` returning `{ status: "ok" }`.

### 7. Frontend JS Modules

**`create.js`** (Create Poll page)
- On load: fetch `GET /api/polls` → render recent poll list.
- Add/remove option fields (bounds: 2–6).
- On form submit: POST to backend → on 201 redirect to `/poll/:slug` → on error display message in-page.

**`vote.js`** (Poll Vote & Results page)
- On load: extract slug from `window.location.pathname` → fetch `GET /api/polls/:slug` → render.
- On vote submit: POST with `{ optionIndex }` → update vote counts and percentage bars in-DOM without reload.
- Copy Share Link: write `http://localhost:3000/poll/:slug` to clipboard.
- Refresh Results: re-fetch poll and re-render.
- On 404: display user-friendly "poll not found" message.

---

## Interface Contracts

### REST API

All request and response bodies are `application/json`.

#### `POST /api/polls`

Request:
```json
{
  "question": "string (3–200 chars)",
  "options":  ["string", "string", "..."]
}
```

Success (201):
```json
{
  "_id":          "objectId",
  "slug":         "abc123",
  "question":     "What is your favourite colour?",
  "options":      [{ "_id": "...", "text": "Red", "votes": 0 }, ...],
  "totalVotes":   0,
  "createdAt":    "ISO8601",
  "expiresAt":    "ISO8601",
  "shareablePath": "/poll/abc123"
}
```

Error (422):
```json
{ "error": "Question must be between 3 and 200 characters." }
```

#### `GET /api/polls`

Success (200):
```json
[
  {
    "slug":       "abc123",
    "question":   "What is your favourite colour?",
    "totalVotes": 42,
    "createdAt":  "ISO8601"
  }
]
```

#### `GET /api/polls/:slug`

Success (200):
```json
{
  "slug":       "abc123",
  "question":   "What is your favourite colour?",
  "options": [
    { "_id": "...", "text": "Red",  "votes": 20, "percentage": 47.62 },
    { "_id": "...", "text": "Blue", "votes": 22, "percentage": 52.38 }
  ],
  "totalVotes": 42,
  "createdAt":  "ISO8601"
}
```

Error (404):
```json
{ "error": "Poll not found." }
```

#### `POST /api/polls/:slug/vote`

Request (either field):
```json
{ "optionIndex": 0 }
```
or
```json
{ "optionId": "64a1b2c3d4e5f6a7b8c9d0e1" }
```

Success (200): same shape as `GET /api/polls/:slug` with updated counts and percentages.

#### `GET /health`

Success (200):
```json
{ "status": "ok", "dbState": 1 }
```

Error (500, when SIMULATE_ERROR=true):
```json
{ "error": "Simulated server error." }
```

---

## Error Handling

| Scenario | HTTP Status | Response shape |
|----------|-------------|----------------|
| Validation failure (create/vote) | 422 | `{ "error": "..." }` |
| Poll not found (get/vote) | 404 | `{ "error": "Poll not found." }` |
| SIMULATE_ERROR=true | 500 | `{ "error": "Simulated server error." }` |
| Unexpected server error | 500 | `{ "error": "Internal server error." }` |
| Slug collision (> 5 retries) | 500 | `{ "error": "Could not generate a unique slug." }` |

A central Express error-handling middleware catches unhandled errors and returns a generic 500 JSON response, ensuring no stack traces leak to clients.

---

## Environment Configuration

### `backend/.env.example`

```
PORT=5000
MONGODB_URI=mongodb://localhost:27017/pollapp
POLL_TTL_DAYS=7
SIMULATE_ERROR=false
```

### `frontend/.env.example`

```
PORT=3000
BACKEND_URL=http://localhost:5000
```

---

## TTL Implementation Detail

`expiresAt` is set at poll creation:

```javascript
const ttlDays = parseInt(process.env.POLL_TTL_DAYS ?? '7', 10);
const expiresAt = new Date(Date.now() + ttlDays * 24 * 60 * 60 * 1000);
```

MongoDB's TTL monitor runs approximately every 60 seconds. After `expiresAt` passes, the document is deleted on the next scan. Any subsequent request for that slug finds no document and receives HTTP 404.

---

## Testing Strategy

### Unit Tests (Jest, `backend/tests/`)

- **`pollResults.test.js`**: Tests for `calculatePollResults()` covering correct percentage computation, `totalVotes=0` edge case, and rounding.
- **`pollValidator.test.js`**: Tests for `validateCreatePoll()` and `validateVote()` covering each invalid-input scenario.
- **`routes.test.js`**: Tests for route handlers using Jest mocks for `PollModel` — no live MongoDB required.

Run with `npm test` in the `backend` directory.

### Property Tests

Property tests use a property-based testing library (e.g., `fast-check` for JavaScript) integrated with Jest. Each property is tagged with its requirement reference.

---

## Correctness Properties

*A property is a characteristic or behavior that should hold true across all valid executions of a system — essentially, a formal statement about what the system should do. Properties serve as the bridge between human-readable specifications and machine-verifiable correctness guarantees.*

### Property 1: Question length validation rejects out-of-range strings

*For any* string submitted as a `question`, the validator SHALL reject it if and only if its trimmed length is less than 3 or greater than 200 characters.

**Validates: Requirements 1.1**

---

### Property 2: Options array size validation rejects out-of-range arrays

*For any* array submitted as `options`, the validator SHALL reject it if and only if the array contains fewer than 2 or more than 6 items.

**Validates: Requirements 1.2**

---

### Property 3: Whitespace-only options are always rejected

*For any* options array where at least one element is composed entirely of whitespace characters, the validator SHALL reject the payload regardless of the content of the remaining elements.

**Validates: Requirements 1.3**

---

### Property 4: Valid poll creation produces zero-initialised vote counts

*For any* valid poll creation payload, the persisted Poll document SHALL have `totalVotes` equal to 0 and each option's `votes` equal to 0 immediately after creation.

**Validates: Requirements 1.5**

---

### Property 5: Valid poll creation response contains all required fields

*For any* valid poll creation payload, the HTTP 201 response SHALL contain `slug`, `question`, `options`, `totalVotes`, and `shareablePath` fields.

**Validates: Requirements 1.6**

---

### Property 6: Question whitespace is trimmed before persistence

*For any* question string with leading or trailing whitespace, the value stored in MongoDB SHALL equal the string with all leading and trailing whitespace removed.

**Validates: Requirements 1.7**

---

### Property 7: Slug format invariant

*For any* successfully created poll, the returned `slug` SHALL consist solely of URL-safe characters and have a length between 6 and 8 characters (inclusive).

**Validates: Requirements 1.4**

---

### Property 8: Percentage calculation correctness

*For any* poll with `totalVotes > 0`, each option's `percentage` returned by `calculatePollResults()` SHALL equal `(option.votes / totalVotes) * 100` rounded to exactly two decimal places; and *for any* poll with `totalVotes === 0`, every option's `percentage` SHALL be `0.00`.

**Validates: Requirements 2.4, 11.1, 11.2**

---

### Property 9: Poll retrieval by slug returns all required fields

*For any* poll that exists in the database, a `GET /api/polls/:slug` request SHALL return a response with `question`, `slug`, `totalVotes`, and an `options` array where every element has `text`, `votes`, and `percentage` fields.

**Validates: Requirements 2.1**

---

### Property 10: Poll list is sorted by creation time descending

*For any* set of polls in the database, the array returned by `GET /api/polls` SHALL be ordered so that each element's `createdAt` is greater than or equal to the `createdAt` of every subsequent element.

**Validates: Requirements 3.1**

---

### Property 11: Poll list items contain only summary fields

*For any* poll in the database, each element in the `GET /api/polls` response SHALL contain `slug`, `question`, `totalVotes`, and `createdAt`, and SHALL NOT contain an `options` array with per-option vote breakdowns.

**Validates: Requirements 3.2**

---

### Property 12: Vote increments exactly one option and totalVotes

*For any* valid poll and any valid `optionIndex` (by index) or `optionId` (by id), casting a vote SHALL increment that option's `votes` by exactly 1 and the poll's `totalVotes` by exactly 1, leaving all other options' vote counts unchanged.

**Validates: Requirements 4.1, 4.2**

---

### Property 13: Vote response contains updated percentages

*For any* successfully cast vote, the HTTP 200 response SHALL contain the updated `votes` for the voted option, the updated `totalVotes`, and recalculated `percentage` values consistent with Property 8.

**Validates: Requirements 4.6**

---

### Property 14: Out-of-bounds optionIndex is rejected

*For any* poll with `n` options and any integer index `i` where `i < 0` or `i >= n`, submitting a vote with `optionIndex = i` SHALL be rejected with HTTP 422.

**Validates: Requirements 4.5**

---

### Property 15: Poll expiresAt is set to now plus configured TTL

*For any* valid poll creation request, the `expiresAt` field stored in MongoDB SHALL be within a 5-second window of `Date.now() + POLL_TTL_DAYS * 86400000` milliseconds.

**Validates: Requirements 9.2**


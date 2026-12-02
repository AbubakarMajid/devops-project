# Implementation Plan: Poll & Quick Vote Application

## Overview

Implement a two-process Node.js application: an Express REST API (port 5000) backed by MongoDB/Mongoose, and a minimal Express static server (port 3000) serving Vanilla JS/HTML/CSS pages. The plan builds from the data layer up through business logic, route handlers, frontend, and finally test suites.

## Tasks

- [x] 1. Set up project structure and configuration
  - [x] 1.1 Scaffold `backend/` directory with `src/`, `tests/`, `package.json`, `.env.example`, `.eslintrc.js`, `.prettierrc`
    - Create all directories: `backend/src/routes/`, `backend/src/models/`, `backend/src/helpers/`, `backend/src/validators/`, `backend/tests/`
    - Add `package.json` with dependencies: `express`, `mongoose`, `dotenv`; devDependencies: `jest`, `supertest`, `fast-check`, `eslint`, `prettier`; scripts: `"start": "node src/server.js"`, `"test": "jest"`, `"lint": "eslint src/**/*.js tests/**/*.js"`
    - Write `backend/.env.example` with `PORT=5000`, `MONGODB_URI=mongodb://localhost:27017/pollapp`, `POLL_TTL_DAYS=7`, `SIMULATE_ERROR=false`
    - Write `.eslintrc.js` (env: node, es2021) and `.prettierrc` (singleQuote, semi)
    - _Requirements: 10.1, 12.1, 12.3_

  - [x] 1.2 Scaffold `frontend/` directory with `src/`, `package.json`, `.env.example`, `.eslintrc.js`, `.prettierrc`
    - Create directories: `frontend/src/public/css/`, `frontend/src/public/js/`
    - Add `package.json` with dependencies: `express`, `dotenv`; devDependencies: `eslint`, `prettier`; scripts: `"start": "node src/server.js"`, `"lint": "eslint src/**/*.js"`
    - Write `frontend/.env.example` with `PORT=3000`, `BACKEND_URL=http://localhost:5000`
    - Write `.eslintrc.js` (env: browser, es2021) and `.prettierrc`
    - _Requirements: 10.2, 12.2, 12.4_

- [x] 2. Implement the data model and core helpers
  - [x] 2.1 Create `backend/src/models/Poll.js` (Mongoose PollModel)
    - Define `optionSchema` with `text` (String, required) and `votes` (Number, default 0, min 0)
    - Define `pollSchema` with `slug` (unique, indexed), `question`, `options`, `totalVotes` (default 0), `expiresAt` (Date, `{ expireAfterSeconds: 0 }` TTL index), and Mongoose `timestamps: true`
    - Export the compiled Mongoose model as `PollModel`
    - _Requirements: 9.1_

  - [x] 2.2 Create `backend/src/helpers/pollResults.js` (`calculatePollResults`)
    - Implement `calculatePollResults(poll)` as a pure function: map over `poll.options`, compute `percentage = totalVotes > 0 ? Math.round((votes / totalVotes) * 100 * 100) / 100 : 0.00`, return new object without mutating input
    - Export the function
    - _Requirements: 2.4, 11.1, 11.2_

  - [x] 2.3 Create `backend/src/helpers/slugGenerator.js`
    - Use alphabet `abcdefghijklmnopqrstuvwxyz0123456789`; randomly pick length between 6 and 8; build slug character by character using `Math.random()`
    - Export `generateSlug()`
    - _Requirements: 1.4_

  - [x] 2.4 Create `backend/src/validators/pollValidator.js`
    - Implement `validateCreatePoll(body)`: trim `question`, reject if trimmed length < 3 or > 200; reject if `options` not an array, length < 2 or > 6; reject if any option is empty after trimming; return `{ valid, errors }`
    - Implement `validateVote(body, optionsLength)`: reject if neither `optionId` nor `optionIndex` present; if `optionIndex` present, reject if `< 0` or `>= optionsLength`; return `{ valid, errors }`
    - _Requirements: 1.1, 1.2, 1.3, 1.7, 4.3, 4.5_

  - [ ]* 2.5 Write property tests for `calculatePollResults` (Property 8)
    - **Property 8: Percentage calculation correctness**
    - Use `fast-check` with `fc.record({ votes: fc.nat(), totalVotes: fc.integer({ min: 1 }) })` to assert `percentage === round((votes/totalVotes)*100, 2)` for `totalVotes > 0`; assert `percentage === 0.00` when `totalVotes === 0`
    - **Validates: Requirements 2.4, 11.1, 11.2**

  - [ ]* 2.6 Write property tests for `validateCreatePoll` (Properties 1, 2, 3)
    - **Property 1: Question length validation rejects out-of-range strings** — use `fc.string()` to assert validator rejects iff trimmed length < 3 or > 200. **Validates: Requirements 1.1**
    - **Property 2: Options array size validation rejects out-of-range arrays** — use `fc.array(fc.string())` to assert validator rejects iff array length < 2 or > 6. **Validates: Requirements 1.2**
    - **Property 3: Whitespace-only options are always rejected** — generate arrays containing at least one all-whitespace string; assert validator always rejects. **Validates: Requirements 1.3**

  - [ ]* 2.7 Write property tests for slug format invariant (Property 7)
    - **Property 7: Slug format invariant**
    - Run `generateSlug()` many times; assert each result matches `/^[a-z0-9]{6,8}$/`
    - **Validates: Requirements 1.4**

- [x] 3. Implement backend Express app and route handlers
  - [x] 3.1 Create `backend/src/server.js` (Express entry point)
    - Load `dotenv`, create Express app, connect Mongoose to `MONGODB_URI`
    - Register JSON body parser and the polls router at `/api`
    - Implement `GET /health`: return `{ status: "ok", dbState: mongoose.connection.readyState }`; return 500 JSON if `SIMULATE_ERROR === "true"`
    - Implement central error-handling middleware (4-arg) returning `{ error: "Internal server error." }` with status 500
    - Start listening on `PORT`
    - _Requirements: 5.1, 5.2_

  - [x] 3.2 Create `backend/src/routes/polls.js` — POST `/api/polls` (create poll)
    - Run `validateCreatePoll`; on failure return 422 `{ error }`
    - Set `expiresAt = new Date(Date.now() + ttlDays * 86400000)` from `POLL_TTL_DAYS` (default 7)
    - Loop up to 5 times: call `generateSlug()`, attempt `new PollModel({...}).save()`; on duplicate-key (11000) retry; on 5th failure return 500
    - On success, respond 201 with full Poll document plus `shareablePath: "/poll/:slug"`
    - _Requirements: 1.1–1.7, 9.2_

  - [x] 3.3 Implement `GET /api/polls` (list polls) in `backend/src/routes/polls.js`
    - Query `PollModel.find({}, 'slug question totalVotes createdAt').sort({ createdAt: -1 })`
    - Return 200 with the array
    - Return 500 JSON if `SIMULATE_ERROR === "true"`
    - _Requirements: 3.1, 3.2, 3.3_

  - [x] 3.4 Implement `GET /api/polls/:slug` (view poll) in `backend/src/routes/polls.js`
    - Find poll by slug; return 404 `{ error: "Poll not found." }` if absent
    - Call `calculatePollResults(poll.toObject())` and return 200 with enriched document
    - _Requirements: 2.1, 2.2, 2.3, 2.4_

  - [x] 3.5 Implement `POST /api/polls/:slug/vote` (cast vote) in `backend/src/routes/polls.js`
    - Find poll by slug; return 404 if absent
    - Run `validateVote(body, poll.options.length)`; return 422 on failure
    - Build `$inc` update for `optionIndex` or `optionId` path; call `findOneAndUpdate` with `{ new: true }` atomically
    - Call `calculatePollResults` on result; return 200 with enriched document
    - _Requirements: 4.1–4.7_

- [x] 4. Checkpoint — Backend core complete
  - Ensure all tests pass, ask the user if questions arise.

- [x] 5. Write backend unit and property tests
  - [x] 5.1 Write `backend/tests/pollResults.test.js`
    - Test `calculatePollResults` with known values: 2 options, totalVotes 42 → correct percentages to 2 dp
    - Test `totalVotes === 0` → all percentages `0.00`
    - Test that the input object is not mutated
    - _Requirements: 11.1, 11.2_

  - [x] 5.2 Write `backend/tests/pollValidator.test.js`
    - Cover every rejection condition for `validateCreatePoll`: question too short, too long, options < 2, options > 6, whitespace-only option
    - Cover every rejection condition for `validateVote`: missing both fields, negative index, index >= length
    - Cover happy-path acceptance for both validators
    - _Requirements: 11.3_

  - [ ]* 5.3 Write property tests in `backend/tests/pollResults.test.js` (Property 8)
    - **Property 8: Percentage calculation correctness**
    - Integrate `fast-check` into the Jest test file; assert universal percentage formula
    - **Validates: Requirements 2.4, 11.1, 11.2**

  - [ ]* 5.4 Write property tests in `backend/tests/pollValidator.test.js` (Properties 1, 2, 3)
    - **Property 1: Question length validation rejects out-of-range strings — Validates: Requirements 1.1**
    - **Property 2: Options array size validation rejects out-of-range arrays — Validates: Requirements 1.2**
    - **Property 3: Whitespace-only options are always rejected — Validates: Requirements 1.3**

  - [x] 5.5 Write `backend/tests/routes.test.js` using Jest + Supertest with mocked PollModel
    - Mock `PollModel` with `jest.mock`; test each route: 201 on valid create, 422 on bad payload, 404 on missing slug, 200 on valid get/vote, 500 on SIMULATE_ERROR
    - No live MongoDB connection required
    - _Requirements: 11.4, 11.5_

  - [ ]* 5.6 Write property tests in `backend/tests/routes.test.js` (Properties 4, 5, 6, 7)
    - **Property 4: Valid poll creation produces zero-initialised vote counts — Validates: Requirements 1.5**
    - **Property 5: Valid poll creation response contains all required fields — Validates: Requirements 1.6**
    - **Property 6: Question whitespace is trimmed before persistence — Validates: Requirements 1.7**
    - **Property 7: Slug format invariant — Validates: Requirements 1.4**

  - [ ]* 5.7 Write route property tests (Properties 9–15) in `backend/tests/routes.test.js`
    - **Property 9: Poll retrieval returns all required fields — Validates: Requirements 2.1**
    - **Property 10: Poll list sorted by createdAt descending — Validates: Requirements 3.1**
    - **Property 11: Poll list items contain only summary fields — Validates: Requirements 3.2**
    - **Property 12: Vote increments exactly one option and totalVotes — Validates: Requirements 4.1, 4.2**
    - **Property 13: Vote response contains updated percentages — Validates: Requirements 4.6**
    - **Property 14: Out-of-bounds optionIndex is rejected — Validates: Requirements 4.5**
    - **Property 15: Poll expiresAt is set to now plus configured TTL — Validates: Requirements 9.2**

- [x] 6. Implement the frontend static server
  - [x] 6.1 Create `frontend/src/server.js`
    - Load `dotenv`; create Express app; serve `frontend/src/public/` as static files
    - Add route `GET /poll/:slug` → `res.sendFile('poll.html', { root: ... })`
    - Add `GET /health` → `res.json({ status: 'ok' })`
    - Listen on `PORT` (default 3000)
    - _Requirements: 6.1, 7.1, 8.1_

  - [x] 6.2 Create `frontend/src/public/css/styles.css`
    - Style layout: centered container, form inputs, option rows with add/remove buttons, percentage bar (using `width` set by JS), result display, error message area, copy-link button
    - _Requirements: 7.2, 7.3, 8.3_

- [x] 7. Implement Create Poll page
  - [x] 7.1 Create `frontend/src/public/index.html`
    - Include form with question input and two initial option inputs, "Add Option" / "Remove" buttons, submit button, error display `<div>`, and a recent-polls list `<section>`
    - Link `styles.css` and `create.js`
    - _Requirements: 7.1, 7.2_

  - [x] 7.2 Create `frontend/src/public/js/create.js`
    - On `DOMContentLoaded`: fetch `GET http://localhost:5000/api/polls` → render recent polls list (question + totalVotes); each item links to `/poll/:slug`
    - Add option: append new `<input>` up to max 6; guard against exceeding limit
    - Remove option: remove last/targeted `<input>` down to min 2
    - Form submit: collect question and options, `POST http://localhost:5000/api/polls`; on 201 → `window.location = /poll/:slug`; on error → display error message in-page without navigation
    - _Requirements: 7.2, 7.3, 7.4, 7.5, 7.6, 7.7, 7.8_

- [x] 8. Implement Poll Vote & Results page
  - [x] 8.1 Create `frontend/src/public/poll.html`
    - Include poll question heading, options list (each with vote count, percentage bar, and vote button), copy-share-link button, refresh-results button, and error/not-found message area
    - Link `styles.css` and `vote.js`
    - _Requirements: 8.1, 8.3, 8.6, 8.7_

  - [x] 8.2 Create `frontend/src/public/js/vote.js`
    - On `DOMContentLoaded`: extract slug from `window.location.pathname`; fetch `GET http://localhost:5000/api/polls/:slug`; render question, options, vote counts, percentage bars
    - On option vote button click: `POST http://localhost:5000/api/polls/:slug/vote` with `{ optionIndex }`; update vote counts and percentage bar widths in-DOM without full reload
    - Copy Share Link button: `navigator.clipboard.writeText('http://localhost:3000/poll/:slug')`
    - Refresh Results button: re-fetch poll and re-render
    - On 404 from any poll request: display user-friendly "poll not found" message
    - _Requirements: 8.2, 8.3, 8.4, 8.5, 8.6, 8.7, 8.8_

- [x] 9. Final checkpoint — Full stack wired
  - Ensure all tests pass, ask the user if questions arise.

## Notes

- Tasks marked with `*` are optional and can be skipped for a faster MVP.
- Each task references specific requirements for traceability.
- Checkpoints (tasks 4 and 9) are validation gates; run `npm test` in `backend/` before moving on.
- Property tests use `fast-check` integrated with Jest — no separate runner needed.
- Unit tests (tasks 5.1, 5.2, 5.5) are mandatory; property test sub-tasks (5.3, 5.4, 5.6, 5.7) are optional.
- No live MongoDB is required for route tests — `jest.mock` is used throughout `routes.test.js`.

## Task Dependency Graph

```json
{
  "waves": [
    { "id": 0, "tasks": ["1.1", "1.2"] },
    { "id": 1, "tasks": ["2.1", "2.2", "2.3", "2.4"] },
    { "id": 2, "tasks": ["2.5", "2.6", "2.7", "3.1"] },
    { "id": 3, "tasks": ["3.2", "3.3", "3.4", "3.5", "6.1", "6.2"] },
    { "id": 4, "tasks": ["5.1", "5.2", "5.5", "7.1", "8.1"] },
    { "id": 5, "tasks": ["5.3", "5.4", "5.6", "5.7", "7.2", "8.2"] }
  ]
}
```

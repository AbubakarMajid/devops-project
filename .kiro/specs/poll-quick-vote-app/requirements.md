# Requirements Document

## Introduction

A lightweight Poll & Quick Vote Application consisting of a Node.js/Express backend API (port 5000) and a plain HTML/CSS/JavaScript frontend served by a small Express static server (port 3000). Polls are stored in MongoDB via Mongoose. Voting is anonymous with no duplicate-vote restriction. Each poll carries a TTL and is automatically removed from MongoDB after the period expires; expired-poll lookups return 404. The frontend communicates with the backend directly over `localhost:5000`. No Docker, CI/CD, or cloud infrastructure is produced — only application code, database schema, environment configuration, and unit tests.

## Glossary

- **Backend**: Node.js/Express server running on port 5000 that owns the REST API and database access.
- **Frontend**: Plain HTML/CSS/Vanilla JS application served by a minimal Express static server on port 3000.
- **Poll**: A document in MongoDB containing a question, an ordered array of options with per-option vote counts, a totalVotes counter, a unique slug, and a TTL expiry timestamp.
- **Slug**: A unique, URL-safe string of 6–8 characters that identifies a Poll and appears in shareable links.
- **Option**: A single voteable choice within a Poll, containing a text label and an integer vote count.
- **OptionId**: The MongoDB ObjectId string of an Option subdocument.
- **OptionIndex**: The zero-based integer position of an Option within a Poll's options array.
- **TotalVotes**: The aggregate integer count of all votes cast on a Poll.
- **Percentage**: The floating-point share of TotalVotes attributed to one Option, rounded to two decimal places.
- **TTL**: Time-to-live; the duration after which a Poll document is automatically deleted by MongoDB.
- **Shareable Link**: The URL `http://localhost:3000/poll/:slug` that navigates a browser to the Poll Vote & Results Page for a given Poll.
- **calculatePollResults()**: A pure helper function that computes per-option percentages and returns an enriched poll representation.
- **SIMULATE_ERROR**: An environment-variable flag; when set to `"true"`, designated endpoints return HTTP 500 instead of their normal response.
- **Validator**: The backend module responsible for validating request payloads.
- **PollModel**: The Mongoose model that maps to the polls MongoDB collection.
- **API**: The RESTful HTTP interface exposed by the Backend.

---

## Requirements

### Requirement 1: Create a Poll

**User Story:** As a user, I want to create a poll with a question and answer options so that I can share it with others for voting.

#### Acceptance Criteria

1. WHEN a `POST /api/polls` request is received with a `question` field, THE Backend SHALL reject the request with HTTP 422 and a descriptive error message if the question is fewer than 3 characters or greater than 200 characters.
2. WHEN a `POST /api/polls` request is received with an `options` field, THE Backend SHALL reject the request with HTTP 422 and a descriptive error message if the options array contains fewer than 2 or more than 6 items.
3. WHEN a `POST /api/polls` request is received with an `options` field, THE Backend SHALL reject the request with HTTP 422 and a descriptive error message if any option string is empty after trimming whitespace.
4. WHEN a valid `POST /api/polls` request is received, THE Backend SHALL generate a unique Slug of 6–8 URL-safe characters for the new Poll.
5. WHEN a valid `POST /api/polls` request is received, THE Backend SHALL persist the Poll to MongoDB via PollModel with `totalVotes` initialised to 0 and each option's `votes` initialised to 0.
6. WHEN a valid `POST /api/polls` request is received, THE Backend SHALL respond with HTTP 201 and a JSON body containing the full Poll document including `slug`, `question`, `options`, `totalVotes`, and a `shareablePath` field set to `/poll/:slug`.
7. THE Validator SHALL trim leading and trailing whitespace from the `question` value before validation and persistence.

---

### Requirement 2: View a Poll by Slug

**User Story:** As a user, I want to view a poll's question, options, and current vote counts so that I can decide how to vote and see results.

#### Acceptance Criteria

1. WHEN a `GET /api/polls/:slug` request is received and the matching Poll exists in MongoDB, THE Backend SHALL respond with HTTP 200 and a JSON body containing `question`, `options` (each with `text`, `votes`, and `percentage`), `totalVotes`, and `slug`.
2. WHEN a `GET /api/polls/:slug` request is received and no Poll with that slug exists, THE Backend SHALL respond with HTTP 404 and a JSON error body.
3. WHEN a `GET /api/polls/:slug` request is received and the Poll's TTL has elapsed, THE Backend SHALL respond with HTTP 404 and a JSON error body.
4. WHEN a `GET /api/polls/:slug` response is prepared, THE Backend SHALL compute each option's `percentage` using `calculatePollResults()` such that the value equals `(option.votes / totalVotes) * 100` rounded to two decimal places, or `0.00` when `totalVotes` is 0.

---

### Requirement 3: List Recent Polls

**User Story:** As a user, I want to browse a summary list of recent polls so that I can discover polls to vote on.

#### Acceptance Criteria

1. WHEN a `GET /api/polls` request is received, THE Backend SHALL respond with HTTP 200 and a JSON array of poll summaries sorted by creation time descending.
2. WHEN a `GET /api/polls` response is prepared, THE Backend SHALL include `slug`, `question`, `totalVotes`, and `createdAt` for each poll in the response array, and SHALL omit per-option vote breakdowns from the summary.
3. IF the SIMULATE_ERROR flag is `"true"`, THEN THE Backend SHALL respond to `GET /api/polls` with HTTP 500 and a JSON error body instead of the normal poll list.

---

### Requirement 4: Cast a Vote

**User Story:** As a user, I want to cast a vote on a poll option so that my preference is recorded.

#### Acceptance Criteria

1. WHEN a `POST /api/polls/:slug/vote` request is received with an `optionId` field, THE Backend SHALL atomically increment the matching option's `votes` by 1 and the Poll's `totalVotes` by 1 using a single MongoDB update operation.
2. WHEN a `POST /api/polls/:slug/vote` request is received with an `optionIndex` field, THE Backend SHALL atomically increment the option at that zero-based index's `votes` by 1 and the Poll's `totalVotes` by 1 using a single MongoDB update operation.
3. WHEN a `POST /api/polls/:slug/vote` request is received with neither `optionId` nor `optionIndex`, THE Backend SHALL respond with HTTP 422 and a descriptive error message.
4. WHEN a `POST /api/polls/:slug/vote` request is received and no Poll with that slug exists, THE Backend SHALL respond with HTTP 404 and a JSON error body.
5. WHEN a `POST /api/polls/:slug/vote` request is received with an `optionIndex` that is negative or greater than or equal to the number of options, THE Backend SHALL respond with HTTP 422 and a descriptive error message.
6. WHEN a vote is successfully recorded, THE Backend SHALL respond with HTTP 200 and the updated Poll document including recalculated `percentage` values via `calculatePollResults()`.
7. THE Backend SHALL accept anonymous vote requests without requiring any session, cookie, or authentication token.

---

### Requirement 5: Backend Health Endpoint

**User Story:** As an operator, I want a health endpoint so that I can verify the backend service and its database connection are operational.

#### Acceptance Criteria

1. WHEN a `GET /health` request is received by the Backend, THE Backend SHALL respond with HTTP 200 and a JSON body containing a `status` field and the MongoDB connection state.
2. IF the SIMULATE_ERROR flag is `"true"`, THEN THE Backend SHALL respond to `GET /health` with HTTP 500 and a JSON error body instead of the normal health response.

---

### Requirement 6: Frontend Health Endpoint

**User Story:** As an operator, I want a health endpoint on the frontend server so that I can verify the static serving layer is running.

#### Acceptance Criteria

1. WHEN a `GET /health` request is received by the Frontend server, THE Frontend server SHALL respond with HTTP 200 and a plain-text or JSON body confirming the server is running.

---

### Requirement 7: Create Poll Page (Frontend)

**User Story:** As a user, I want a web page to create a new poll so that I can compose a question and options through a browser interface.

#### Acceptance Criteria

1. THE Frontend SHALL serve `index.html` at the path `/` on port 3000.
2. WHEN the Create Poll Page loads, THE Frontend SHALL render a question text input and a minimum of 2 option input fields.
3. WHEN a user interacts with the Create Poll Page, THE Frontend SHALL allow the user to add option fields up to a maximum of 6 and remove option fields down to a minimum of 2.
4. WHEN the user submits the create-poll form, THE Frontend SHALL call `POST http://localhost:5000/api/polls` with the question and options as a JSON payload.
5. WHEN the Backend returns HTTP 201, THE Frontend SHALL redirect the browser to `/poll/:slug` using the slug returned in the response.
6. WHEN the Backend returns an error response, THE Frontend SHALL display the error message to the user without navigating away from the Create Poll Page.
7. WHEN the Create Poll Page loads, THE Frontend SHALL fetch `GET http://localhost:5000/api/polls` and render a list of recent polls with their questions and total vote counts.
8. WHEN a recent-poll list item is clicked, THE Frontend SHALL navigate the browser to `/poll/:slug` for the selected poll.

---

### Requirement 8: Poll Vote & Results Page (Frontend)

**User Story:** As a user, I want a web page to view a poll, cast my vote, and see live results so that I can participate in and follow a poll.

#### Acceptance Criteria

1. THE Frontend SHALL serve `poll.html` at the path `/poll/:slug` on port 3000.
2. WHEN the Poll Vote & Results Page loads, THE Frontend SHALL extract the slug from the URL and fetch `GET http://localhost:5000/api/polls/:slug`.
3. WHEN the Backend returns a valid poll, THE Frontend SHALL render the question, each option as a voteable element, the current vote count per option, and a percentage bar proportional to `percentage`.
4. WHEN the user selects an option and submits a vote, THE Frontend SHALL call `POST http://localhost:5000/api/polls/:slug/vote` with the selected `optionIndex`.
5. WHEN the vote response is received, THE Frontend SHALL update the displayed vote counts and percentage bars without a full page reload.
6. THE Frontend SHALL provide a Copy Share Link button that writes `http://localhost:3000/poll/:slug` to the clipboard.
7. THE Frontend SHALL provide a Refresh Results button that re-fetches `GET http://localhost:5000/api/polls/:slug` and updates the displayed results.
8. WHEN the Backend returns HTTP 404 for a poll lookup, THE Frontend SHALL display a user-friendly "poll not found" message instead of raw error output.

---

### Requirement 9: Poll TTL and Automatic Expiry

**User Story:** As a user, I want polls to expire automatically after their TTL so that stale polls do not accumulate indefinitely.

#### Acceptance Criteria

1. THE PollModel SHALL include a `expiresAt` field indexed with a MongoDB TTL index so that MongoDB automatically deletes the document when `expiresAt` is reached.
2. WHEN a Poll is created, THE Backend SHALL set `expiresAt` to the current UTC time plus the configured TTL duration (default 7 days) sourced from an environment variable.
3. WHEN a request targets an expired Poll, THE Backend SHALL respond with HTTP 404 as specified in Requirement 2 criteria 3.

---

### Requirement 10: Environment Configuration

**User Story:** As a developer, I want environment variable templates so that I can configure the application without modifying source code.

#### Acceptance Criteria

1. THE Backend SHALL include a `.env.example` file at `backend/.env.example` listing `PORT`, `MONGODB_URI`, `POLL_TTL_DAYS`, and `SIMULATE_ERROR` with placeholder values.
2. THE Frontend SHALL include a `.env.example` file at `frontend/.env.example` listing `PORT` and `BACKEND_URL` with placeholder values.

---

### Requirement 11: Backend Unit Tests

**User Story:** As a developer, I want automated unit tests so that I can verify validation logic, percentage calculations, and route handlers in isolation.

#### Acceptance Criteria

1. THE Backend test suite SHALL include Jest tests covering the `calculatePollResults()` helper for correct percentage computation when `totalVotes` is greater than 0.
2. THE Backend test suite SHALL include Jest tests covering the `calculatePollResults()` helper for returning `0.00` percentages when `totalVotes` is 0.
3. THE Backend test suite SHALL include Jest tests covering the Validator for each invalid-input scenario defined in Requirement 1.
4. THE Backend test suite SHALL include Jest tests for route handlers using mocked PollModel instances so that no live MongoDB connection is required.
5. THE Backend test suite SHALL be runnable with `npm test` in the `backend` directory.

---

### Requirement 12: Code Quality Tooling

**User Story:** As a developer, I want ESLint and Prettier configured across both the backend and frontend so that code style is enforced consistently.

#### Acceptance Criteria

1. THE Backend SHALL include ESLint and Prettier configuration files at the `backend` directory root.
2. THE Frontend SHALL include ESLint and Prettier configuration files at the `frontend` directory root.
3. THE Backend SHALL include an npm script `lint` that runs ESLint on all JavaScript source files in the `backend` directory.
4. THE Frontend SHALL include an npm script `lint` that runs ESLint on all JavaScript source files in the `frontend` directory.

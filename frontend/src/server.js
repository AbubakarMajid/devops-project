'use strict';

require('dotenv/config');

const express = require('express');
const path = require('path');

const app = express();

// Serve static files from the public directory
app.use(express.static(path.join(__dirname, 'public')));

// Client-side routing: serve poll.html for any /poll/:slug URL
app.get('/poll/:slug', (req, res) => {
  res.sendFile('poll.html', { root: path.join(__dirname, 'public') });
});

// Health check endpoint
app.get('/health', (req, res) => {
  res.json({ status: 'ok' });
});

const PORT = process.env.PORT || 3000;

app.listen(PORT, () => {
  console.log(`Frontend server listening on port ${PORT}`);
});

module.exports = app;

'use strict';

require('dotenv/config');

const express = require('express');
const cors = require('cors');
const mongoose = require('mongoose');
const pollsRouter = require('./routes/polls');

const app = express();

// CORS — allow the frontend origin (port 3000) to call the API
const allowedOrigin = process.env.FRONTEND_ORIGIN || 'http://localhost:3000';
app.use(cors({ origin: allowedOrigin }));

// JSON body parser
app.use(express.json());

// Connect to MongoDB
const MONGODB_URI =
  process.env.MONGODB_URI || 'mongodb://localhost:27017/pollapp';

mongoose.connect(MONGODB_URI).catch((err) => {
  console.error('MongoDB connection error:', err);
});

// Routes
app.use('/api', pollsRouter);

// Health check
app.get('/health', (req, res) => {
  if (process.env.SIMULATE_ERROR === 'true') {
    return res
      .status(500)
      .json({ status: 'error', message: 'Simulated failure' });
  }

  const isConnected = mongoose.connection.readyState === 1;
  if (isConnected) {
    return res.status(200).json({ status: 'ok', db: 'connected' });
  }
  return res.status(503).json({ status: 'error', db: 'disconnected' });
});

// Central error-handling middleware (4-arg signature required by Express)
// eslint-disable-next-line no-unused-vars
app.use((err, req, res, next) => {
  console.error(err);
  res.status(500).json({ error: 'Internal server error.' });
});

// Start server
const PORT = process.env.PORT || 5000;
app.listen(PORT, () => {
  console.log(`Backend server listening on port ${PORT}`);
});

module.exports = app;

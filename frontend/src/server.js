'use strict';

require('dotenv/config');

const express = require('express');
const http = require('http');
const https = require('https');
const path = require('path');

const app = express();

app.set('trust proxy', 1);
app.disable('x-powered-by');

// Optional same-origin API proxy for local development / docker compose.
// In AWS the ALB routes /api/* straight to the backend, so BACKEND_URL is unset.
const BACKEND_URL = process.env.BACKEND_URL;
if (BACKEND_URL) {
  const target = new URL(BACKEND_URL);
  const transport = target.protocol === 'https:' ? https : http;
  app.use('/api', (req, res) => {
    const upstream = transport.request(
      {
        protocol: target.protocol,
        hostname: target.hostname,
        port: target.port,
        path: req.originalUrl,
        method: req.method,
        headers: { ...req.headers, host: target.host },
      },
      (upRes) => {
        res.writeHead(upRes.statusCode, upRes.headers);
        upRes.pipe(res);
      },
    );
    upstream.on('error', (err) => {
      console.error('API proxy error:', err.message);
      if (!res.headersSent) {
        res.status(502).json({ error: 'Backend unavailable.' });
      }
    });
    req.pipe(upstream);
  });
}

// Serve static files from the public directory
app.use(express.static(path.join(__dirname, 'public')));

// Client-side routing: serve poll.html for any /poll/:slug URL
app.get('/poll/:slug', (req, res) => {
  res.sendFile('poll.html', { root: path.join(__dirname, 'public') });
});

// Health check endpoint (Docker HEALTHCHECK + ALB target group)
app.get('/health', (req, res) => {
  res.json({ status: 'ok' });
});

function start() {
  const PORT = process.env.PORT || 3000;
  const server = app.listen(PORT, () => {
    console.log(`Frontend server listening on port ${PORT}`);
  });

  // Graceful shutdown so in-flight requests finish during rolling deploys.
  const shutdown = (signal) => {
    console.log(`${signal} received — shutting down gracefully`);
    const forceExit = setTimeout(() => process.exit(1), 10000);
    forceExit.unref();
    server.close(() => {
      clearTimeout(forceExit);
      process.exit(0);
    });
  };
  process.on('SIGTERM', () => shutdown('SIGTERM'));
  process.on('SIGINT', () => shutdown('SIGINT'));

  return server;
}

// Only bind the port when run directly (not when imported by tests).
if (require.main === module) {
  start();
}

module.exports = app;
module.exports.start = start;

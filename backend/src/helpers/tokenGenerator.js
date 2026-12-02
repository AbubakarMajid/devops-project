'use strict';

const crypto = require('crypto');

/**
 * Generates a cryptographically random 32-character hex token.
 * Used as the creator token stored with a poll.
 * @returns {string}
 */
function generateToken() {
  return crypto.randomBytes(16).toString('hex');
}

module.exports = { generateToken };

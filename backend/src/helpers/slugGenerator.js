const ALPHABET = 'abcdefghijklmnopqrstuvwxyz0123456789';
const MIN_LENGTH = 6;
const MAX_LENGTH = 8;

/**
 * Generates a random slug of 6–8 characters using [a-z0-9].
 * @returns {string}
 */
function generateSlug() {
  const length =
    MIN_LENGTH + Math.floor(Math.random() * (MAX_LENGTH - MIN_LENGTH + 1));

  let slug = '';
  for (let i = 0; i < length; i++) {
    slug += ALPHABET[Math.floor(Math.random() * ALPHABET.length)];
  }
  return slug;
}

module.exports = { generateSlug };

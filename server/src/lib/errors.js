export class ApiError extends Error {
  constructor(status, code, message, details) {
    super(message || code);
    this.status = status;
    this.code = code;
    this.details = details;
  }
}

export const badRequest = (code, message, details) => new ApiError(400, code, message, details);
export const unauthorized = (message = 'Authentication required') => new ApiError(401, 'unauthorized', message);
export const forbidden = (message = 'Not allowed', code = 'forbidden') => new ApiError(403, code, message);
export const notFound = (message = 'Not found') => new ApiError(404, 'not_found', message);
export const conflict = (code, message, details) => new ApiError(409, code, message, details);
export const tooMany = (retryAfterSec) => new ApiError(429, 'rate_limited', 'Too many requests', { retryAfterSec });
export const unavailable = (code, message) => new ApiError(503, code, message);

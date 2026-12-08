// Tiny input validators. Each throws ApiError(400) with a field-specific code.
import { badRequest } from './errors.js';

export function str(body, field, { min = 0, max = 1000, optional = false, trim = true } = {}) {
  let v = body?.[field];
  if (v === undefined || v === null || v === '') {
    if (optional) return null;
    throw badRequest('invalid_field', `${field} is required`, { field });
  }
  if (typeof v !== 'string') throw badRequest('invalid_field', `${field} must be a string`, { field });
  if (trim) v = v.trim();
  // Strip control characters except newline and tab.
  v = v.replace(/[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F]/g, '');
  if (v.length < min || v.length > max) {
    throw badRequest('invalid_field', `${field} must be ${min}–${max} characters`, { field });
  }
  return v;
}

export function int(body, field, { min = -Infinity, max = Infinity, optional = false } = {}) {
  const v = body?.[field];
  if (v === undefined || v === null) {
    if (optional) return null;
    throw badRequest('invalid_field', `${field} is required`, { field });
  }
  if (!Number.isInteger(v) || v < min || v > max) {
    throw badRequest('invalid_field', `${field} must be an integer between ${min} and ${max}`, { field });
  }
  return v;
}

export function bool(body, field, { optional = true, fallback = null } = {}) {
  const v = body?.[field];
  if (v === undefined || v === null) {
    if (optional) return fallback;
    throw badRequest('invalid_field', `${field} is required`, { field });
  }
  if (typeof v !== 'boolean') throw badRequest('invalid_field', `${field} must be true or false`, { field });
  return v;
}

export function oneOf(body, field, values, { optional = false, fallback = null } = {}) {
  const v = body?.[field];
  if (v === undefined || v === null) {
    if (optional) return fallback;
    throw badRequest('invalid_field', `${field} is required`, { field });
  }
  if (!values.includes(v)) throw badRequest('invalid_field', `${field} must be one of ${values.join(', ')}`, { field });
  return v;
}

export function idList(body, field, { max = 256, optional = false } = {}) {
  const v = body?.[field];
  if (v === undefined || v === null) {
    if (optional) return [];
    throw badRequest('invalid_field', `${field} is required`, { field });
  }
  if (!Array.isArray(v) || v.length > max || !v.every((x) => typeof x === 'string' && x.length > 0 && x.length <= 64)) {
    throw badRequest('invalid_field', `${field} must be a list of up to ${max} ids`, { field });
  }
  return [...new Set(v)];
}

export function strList(body, field, { max = 20, maxLen = 64, optional = true } = {}) {
  const v = body?.[field];
  if (v === undefined || v === null) {
    if (optional) return [];
    throw badRequest('invalid_field', `${field} is required`, { field });
  }
  if (!Array.isArray(v) || v.length > max || !v.every((x) => typeof x === 'string' && x.trim().length > 0 && x.length <= maxLen)) {
    throw badRequest('invalid_field', `${field} must be a list of up to ${max} short strings`, { field });
  }
  return v.map((x) => x.trim());
}

export function httpsUrl(value, field = 'url') {
  try {
    const u = new URL(value);
    if (u.protocol !== 'https:' && u.protocol !== 'http:') throw new Error();
    return u.toString();
  } catch {
    throw badRequest('invalid_field', `${field} must be an http(s) link`, { field });
  }
}

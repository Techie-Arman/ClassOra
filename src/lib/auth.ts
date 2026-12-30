import { createClient } from '@/lib/supabase/client';
import { UserRole } from '@/types/database';

export interface AppUser {
  id: string;
  email: string;
  fullName: string;
  role: UserRole;
}

const STORAGE_KEY = 'classora-auth-user';

export function getStoredUser(): AppUser | null {
  if (typeof window === 'undefined') return null;

  const rawUser = window.localStorage.getItem(STORAGE_KEY);
  if (!rawUser) return null;

  try {
    const storedUser = JSON.parse(rawUser) as AppUser & { isDemo?: boolean };
    if (storedUser.isDemo) {
      window.localStorage.removeItem(STORAGE_KEY);
      return null;
    }
    return storedUser;
  } catch {
    window.localStorage.removeItem(STORAGE_KEY);
    return null;
  }
}

export function storeUser(user: AppUser) {
  window.localStorage.setItem(STORAGE_KEY, JSON.stringify(user));
}

export function clearStoredUser() {
  window.localStorage.removeItem(STORAGE_KEY);
}

export async function restoreUser(
  role: UserRole
): Promise<{ user: AppUser | null; error?: string }> {
  const supabase = createClient();
  if (!supabase) return { user: null };

  const { data: authData, error: authError } = await supabase.auth.getUser();
  if (authError) return { user: null, error: 'Unable to verify user. Please sign in again.' };
  if (!authData.user) {
    clearStoredUser();
    return { user: null };
  }

  const { data: profile, error: profileError } = await supabase
    .from('profiles')
    .select('id, email, full_name, role')
    .eq('id', authData.user.id)
    .single();

  if (profileError || !profile) {
    clearStoredUser();
    return { user: null, error: 'Your account has no ClassOra profile. Contact your administrator.' };
  }

  if (profile.role === 'pending') {
    await supabase.auth.signOut();
    clearStoredUser();
    return { user: null, error: 'Your professor registration is awaiting administrator approval.' };
  }

  if (profile.role !== 'professor' && profile.role !== 'student') {
    clearStoredUser();
    return { user: null, error: 'Your account has an invalid portal role. Contact your administrator.' };
  }

  if (profile.role !== role) {
    return { user: null, error: `This account is registered as a ${profile.role}.` };
  }

  const user: AppUser = {
    id: profile.id,
    email: profile.email,
    fullName: profile.full_name,
    role: profile.role,
  };
  storeUser(user);
  return { user };
}

export async function signIn(
  email: string,
  password: string,
  role: UserRole
): Promise<{ user: AppUser | null; error?: string; requiresEmailConfirmation?: boolean }> {
  const normalizedEmail = email.trim().toLowerCase();
  const supabase = createClient();
  if (!supabase) {
    return {
      user: null,
      error: 'Supabase is not configured. Configure email/password authentication before signing in.',
    };
  }

  const { data, error } = await supabase.auth.signInWithPassword({
    email: normalizedEmail,
    password,
  });

  if (error || !data.user) {
    const requiresEmailConfirmation =
      error?.code === 'email_not_confirmed' ||
      error?.message.toLowerCase().includes('email not confirmed') === true;
    return {
      user: null,
      error: requiresEmailConfirmation
        ? 'Confirm your email address before signing in.'
        : error?.message || 'Unable to sign in.',
      requiresEmailConfirmation,
    };
  }

  const { data: profile, error: profileError } = await supabase
    .from('profiles')
    .select('id, email, full_name, role')
    .eq('id', data.user.id)
    .single();

  if (profileError || !profile) {
    await supabase.auth.signOut();
    return { user: null, error: 'Your account has no ClassOra profile. Contact your administrator.' };
  }

  if (profile.role === 'pending') {
    await supabase.auth.signOut();
    return { user: null, error: 'Your professor registration is awaiting administrator approval.' };
  }

  if (profile.role !== 'professor' && profile.role !== 'student') {
    await supabase.auth.signOut();
    return { user: null, error: 'Your account has an invalid portal role. Contact your administrator.' };
  }

  if (profile.role !== role) {
    await supabase.auth.signOut();
    return { user: null, error: `This account is registered as a ${profile.role}.` };
  }

  const user: AppUser = {
    id: profile.id,
    email: profile.email,
    fullName: profile.full_name,
    role: profile.role,
  };
  storeUser(user);
  return { user };
}

export async function resendSignupConfirmation(
  email: string,
  role: UserRole
): Promise<{ message?: string; error?: string }> {
  const supabase = createClient();
  if (!supabase) {
    return { error: 'Supabase is not configured. Add its URL and publishable key before resending confirmation.' };
  }

  const callbackUrl = new URL('/auth/callback', window.location.origin);
  callbackUrl.searchParams.set('next', role === 'professor' ? '/professor' : '/student');

  const { error } = await supabase.auth.resend({
    type: 'signup',
    email: email.trim().toLowerCase(),
    options: { emailRedirectTo: callbackUrl.toString() },
  });

  if (error) return { error: error.message };
  return { message: 'Confirmation email sent. Check your inbox and spam folder.' };
}

export async function signUp(
  fullName: string,
  email: string,
  password: string,
  role: UserRole
): Promise<{ message?: string; error?: string }> {
  const supabase = createClient();
  if (!supabase) {
    return { error: 'Supabase is not configured. Add its URL and publishable key before creating an account.' };
  }

  const callbackUrl = new URL('/auth/callback', window.location.origin);
  callbackUrl.searchParams.set('next', role === 'professor' ? '/professor' : '/student');

  const { data, error } = await supabase.auth.signUp({
    email: email.trim().toLowerCase(),
    password,
    options: {
      data: {
        full_name: fullName.trim(),
        requested_role: role,
      },
      emailRedirectTo: callbackUrl.toString(),
    },
  });

  if (error) return { error: error.message };
  if (!data.user) return { error: 'User not found. Please try again.' };

  clearStoredUser();
  if (data.session) {
    await supabase.auth.signOut();
    clearStoredUser();
  }

  return {
    message: role === 'professor'
      ? 'Registration received. Confirm your email if prompted; an administrator must approve professor access before you can sign in.'
      : 'Account created. Confirm your email if prompted, then sign in to your student portal.',
  };
}

export async function signOut() {
  const supabase = createClient();
  try {
    if (supabase) await supabase.auth.signOut();
  } finally {
    clearStoredUser();
  }
}

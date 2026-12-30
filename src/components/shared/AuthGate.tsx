'use client';

import { FormEvent, ReactNode, useEffect, useState } from 'react';
import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { LogIn, LogOut, UserPlus } from 'lucide-react';
import { AppUser, resendSignupConfirmation, restoreUser, signIn, signOut, signUp } from '@/lib/auth';
import { UserRole } from '@/types/database';

interface AuthGateProps {
  role: UserRole;
  children: (user: AppUser) => ReactNode;
}

export function AuthGate({ role, children }: AuthGateProps) {
  const router = useRouter();
  const [user, setUser] = useState<AppUser | null>(null);
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [fullName, setFullName] = useState('');
  const [isSignUp, setIsSignUp] = useState(false);
  const [error, setError] = useState('');
  const [success, setSuccess] = useState('');
  const [canResendConfirmation, setCanResendConfirmation] = useState(false);
  const [isLoading, setIsLoading] = useState(true);

  useEffect(() => {
    let active = true;
    void restoreUser(role).then((result) => {
      if (!active) return;
      setUser(result.user);
      setError(result.error || '');
      setIsLoading(false);
    }).catch(() => {
      if (!active) return;
      setError('Unable to verify your sign-in. Please try again.');
      setIsLoading(false);
    });
    return () => {
      active = false;
    };
  }, [role]);

  const handleSubmit = async (event: FormEvent<HTMLFormElement>) => {
    event.preventDefault();
    setError('');
    setSuccess('');
    setCanResendConfirmation(false);
    setIsLoading(true);
    try {
      if (isSignUp) {
        const result = await signUp(fullName, email, password, role);
        if (result.error) {
          setError(result.error);
        } else {
          setSuccess(result.message || 'Account created. You can now sign in.');
          setIsSignUp(false);
          setPassword('');
        }
      } else {
        const result = await signIn(email, password, role);
        if (!result.user) {
          setError(result.error || 'Unable to sign in.');
          setCanResendConfirmation(result.requiresEmailConfirmation || false);
        } else {
          setUser(result.user);
        }
      }
    } catch {
      setError('The sign-in service is unavailable. Check your connection and try again.');
    } finally {
      setIsLoading(false);
    }
  };

  const handleResendConfirmation = async () => {
    setError('');
    setSuccess('');
    setIsLoading(true);
    try {
      const result = await resendSignupConfirmation(email, role);
      if (result.error) setError(result.error);
      else {
        setSuccess(result.message || 'Confirmation email sent.');
        setCanResendConfirmation(false);
      }
    } catch {
      setError('Unable to resend the confirmation email. Check your connection and try again.');
    } finally {
      setIsLoading(false);
    }
  };

  const handleSignOut = async () => {
    await signOut();
    setUser(null);
    router.push('/');
  };

  if (isLoading) {
    return <div className="min-h-screen flex items-center justify-center font-mono text-sm">Checking access...</div>;
  }

  if (!user) {
    const isProfessor = role === 'professor';
    return (
      <main className="min-h-screen bg-[#F8FAFC] text-[#0F172A] flex items-center justify-center p-4">
        <form onSubmit={handleSubmit} className="w-full max-w-md bg-white border-2 border-[#0F172A] shadow-[5px_5px_0px_#0F172A] p-6 sm:p-8 space-y-5">
          <div className="flex items-center justify-between gap-4">
            <div>
              <p className="font-mono text-xs font-bold text-blue-700 uppercase">ClassOra access</p>
              <h1 className="font-display text-3xl font-black mt-1">
                {isSignUp ? (isProfessor ? 'Professor sign up' : 'Student sign up') : (isProfessor ? 'Professor login' : 'Student login')}
              </h1>
            </div>
            {isSignUp
              ? <UserPlus className="w-8 h-8 text-blue-600" />
              : <LogIn className="w-8 h-8 text-blue-600" />}
          </div>
          <p className="text-sm text-[#475569]">
            {isSignUp
              ? isProfessor
                ? 'Create a professor account. Professor access is enabled after administrator approval.'
                : 'Create an account for the student portal.'
              : `Sign in before entering the ${isProfessor ? 'teaching' : 'student'} dashboard.`}
          </p>
          {isSignUp && (
            <label className="block space-y-1">
              <span className="font-mono text-xs font-bold">Full name</span>
              <input value={fullName} onChange={(event) => setFullName(event.target.value)} type="text" autoComplete="name" required className="w-full border-2 border-[#0F172A] px-3 py-2 font-mono text-sm" />
            </label>
          )}
          <label className="block space-y-1">
            <span className="font-mono text-xs font-bold">Email</span>
            <input value={email} onChange={(event) => setEmail(event.target.value)} type="email" autoComplete="email" required className="w-full border-2 border-[#0F172A] px-3 py-2 font-mono text-sm" />
          </label>
          <label className="block space-y-1">
            <span className="font-mono text-xs font-bold">Password</span>
            <input value={password} onChange={(event) => setPassword(event.target.value)} type="password" autoComplete={isSignUp ? 'new-password' : 'current-password'} minLength={isSignUp ? 6 : undefined} required className="w-full border-2 border-[#0F172A] px-3 py-2 font-mono text-sm" />
          </label>
          {error && <p className="border-2 border-rose-600 bg-rose-50 p-3 text-sm text-rose-800">{error}</p>}
          {success && <p className="border-2 border-emerald-700 bg-emerald-50 p-3 text-sm text-emerald-900">{success}</p>}
          {canResendConfirmation && (
            <button type="button" disabled={isLoading} onClick={() => void handleResendConfirmation()} className="w-full text-center text-sm font-mono font-bold underline disabled:opacity-50">
              {isLoading ? 'Sending confirmation...' : 'Resend confirmation email'}
            </button>
          )}
          <button disabled={isLoading} className="w-full border-2 border-[#0F172A] text-[#0F172A] bg-white hover:bg-[#0F172A] hover:text-white transition-all font-bold shadow-[2px_2px_0px_#0F172A] hover:shadow-none hover:translate-x-0.5 hover:translate-y-0.5 px-4 py-3 font-mono disabled:opacity-50">
            {isLoading ? (isSignUp ? 'Creating account...' : 'Signing in...') : (isSignUp ? 'Create account' : 'Sign in')}
          </button>
          <p className="text-center text-sm font-mono">
            {isSignUp ? 'Already have an account?' : 'New to ClassOra?'}{' '}
            <button
              type="button"
              onClick={() => {
                const nextIsSignUp = !isSignUp;
                setIsSignUp(nextIsSignUp);
                setError('');
                setSuccess('');
                if (nextIsSignUp) {
                  setFullName('');
                  setEmail('');
                  setPassword('');
                }
              }}
              className="font-bold underline"
            >
              {isSignUp ? 'Sign in' : 'Sign up'}
            </button>
          </p>
          <Link href="/" className="block text-center text-sm font-mono underline">Back to home</Link>
        </form>
      </main>
    );
  }

  return (
    <>
      <div className="fixed bottom-3 right-3 z-50">
        <button onClick={handleSignOut} className="flex items-center gap-2 border-2 border-[#0F172A] text-[#0F172A] bg-white hover:bg-[#0F172A] hover:text-white transition-all font-bold shadow-[2px_2px_0px_#0F172A] hover:shadow-none hover:translate-x-0.5 hover:translate-y-0.5 px-3 py-2 font-mono text-xs">
          <LogOut className="w-3.5 h-3.5" /> Sign out
        </button>
      </div>
      {children(user)}
    </>
  );
}

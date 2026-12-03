"use client";

import React, {
  createContext,
  useCallback,
  useContext,
  useEffect,
  useState,
} from "react";
import {
  api,
  clearStoredAuth,
  getStoredTokens,
  getStoredUser,
  setStoredAuth,
  type User,
} from "./api";

interface AuthContextValue {
  user: User | null;
  isLoading: boolean;
  login: (email: string, password: string) => Promise<void>;
  register: (input: {
    name: string;
    email: string;
    password: string;
    currency?: string;
  }) => Promise<void>;
  logout: () => Promise<void>;
}

const AuthContext = createContext<AuthContextValue | undefined>(undefined);

/**
 * Provides authenticated user state, login/register/logout actions, and session restoration.
 */
export function AuthProvider({ children }: { children: React.ReactNode }) {
  const [user, setUser] = useState<User | null>(null);
  const [isLoading, setIsLoading] = useState<boolean>(true);

  useEffect(() => {
    let active = true;

    async function bootstrap() {
      const { accessToken, refreshToken } = getStoredTokens();
      if (!accessToken && !refreshToken) {
        if (active) {
          setUser(null);
          setIsLoading(false);
        }
        return;
      }

      const cached = getStoredUser();
      if (cached && active) {
        setUser(cached);
      }

      try {
        const res = await api.me();
        if (active) {
          setUser(res.user);
          const tokens = getStoredTokens();
          if (tokens.accessToken && tokens.refreshToken) {
            setStoredAuth(tokens.accessToken, tokens.refreshToken, res.user);
          }
        }
      } catch {
        if (active) {
          clearStoredAuth();
          setUser(null);
        }
      } finally {
        if (active) {
          setIsLoading(false);
        }
      }
    }

    void bootstrap();
    return () => {
      active = false;
    };
  }, []);

  const login = useCallback(async (email: string, password: string) => {
    const res = await api.login({ email, password });
    setStoredAuth(res.accessToken, res.refreshToken, res.user);
    setUser(res.user);
  }, []);

  const register = useCallback(
    async (input: {
      name: string;
      email: string;
      password: string;
      currency?: string;
    }) => {
      const res = await api.register(input);
      setStoredAuth(res.accessToken, res.refreshToken, res.user);
      setUser(res.user);
    },
    []
  );

  const logout = useCallback(async () => {
    const { refreshToken } = getStoredTokens();
    try {
      await api.logout(refreshToken);
    } catch {
      // Ignore network/token errors on logout and clear local session
    } finally {
      clearStoredAuth();
      setUser(null);
    }
  }, []);

  return (
    <AuthContext.Provider value={{ user, isLoading, login, register, logout }}>
      {children}
    </AuthContext.Provider>
  );
}

/**
 * Access current authentication state and actions.
 */
export function useAuth(): AuthContextValue {
  const ctx = useContext(AuthContext);
  if (!ctx) {
    throw new Error("useAuth must be used within an AuthProvider");
  }
  return ctx;
}

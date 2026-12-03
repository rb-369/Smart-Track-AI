import { createHash } from "node:crypto";
import { MongoMemoryServer } from "mongodb-memory-server";
import { afterAll, beforeAll, beforeEach, describe, expect, it } from "vitest";
import { buildApp } from "../src/app.js";
import { connectDb, disconnectDb } from "../src/db.js";
import { User } from "../src/models/User.js";

describe("Auth routes", () => {
  let mongod: MongoMemoryServer;

  beforeAll(async () => {
    mongod = await MongoMemoryServer.create();
    await connectDb(mongod.getUri());
  }, 60_000);

  afterAll(async () => {
    await disconnectDb();
    await mongod.stop();
  });

  beforeEach(async () => {
    await User.deleteMany({});
  });

  it("registers a user, hashes password and refresh token, and returns 201", async () => {
    const app = buildApp();
    const res = await app.inject({
      method: "POST",
      url: "/api/auth/register",
      payload: {
        email: "  Alice@Example.com ",
        password: "secret123",
        name: "Alice",
      },
    });

    expect(res.statusCode).toBe(201);
    const body = res.json();
    expect(body.user).toMatchObject({
      email: "alice@example.com",
      name: "Alice",
      currency: "INR",
    });
    expect(typeof body.user.id).toBe("string");
    expect(typeof body.accessToken).toBe("string");
    expect(typeof body.refreshToken).toBe("string");

    const stored = await User.findOne({ email: "alice@example.com" }).lean();
    expect(stored).not.toBeNull();
    expect(stored?.passwordHash).not.toBe("secret123");
    const expectedHash = createHash("sha256")
      .update(body.refreshToken)
      .digest("hex");
    expect(stored?.refreshTokens).toHaveLength(1);
    expect(stored?.refreshTokens[0]?.tokenHash).toBe(expectedHash);

    await app.close();
  });

  it("returns 409 on duplicate email registration", async () => {
    const app = buildApp();
    const first = await app.inject({
      method: "POST",
      url: "/api/auth/register",
      payload: {
        email: "dup@example.com",
        password: "secret123",
        name: "First",
      },
    });
    expect(first.statusCode).toBe(201);

    const second = await app.inject({
      method: "POST",
      url: "/api/auth/register",
      payload: {
        email: "DUP@example.com",
        password: "otherpassword",
        name: "Second",
      },
    });
    expect(second.statusCode).toBe(409);

    await app.close();
  });

  it("logs in with valid credentials and rejects invalid password with 401", async () => {
    const app = buildApp();
    await app.inject({
      method: "POST",
      url: "/api/auth/register",
      payload: {
        email: "bob@example.com",
        password: "correct-password",
        name: "Bob",
        currency: "USD",
      },
    });

    const badLogin = await app.inject({
      method: "POST",
      url: "/api/auth/login",
      payload: {
        email: "bob@example.com",
        password: "wrong-password",
      },
    });
    expect(badLogin.statusCode).toBe(401);

    const goodLogin = await app.inject({
      method: "POST",
      url: "/api/auth/login",
      payload: {
        email: "bob@example.com",
        password: "correct-password",
      },
    });
    expect(goodLogin.statusCode).toBe(200);
    const body = goodLogin.json();
    expect(body.user).toMatchObject({
      email: "bob@example.com",
      name: "Bob",
      currency: "USD",
    });
    expect(typeof body.accessToken).toBe("string");
    expect(typeof body.refreshToken).toBe("string");

    await app.close();
  });

  it("protects /api/auth/me and enforces multi-user isolation", async () => {
    const app = buildApp();

    const unauth = await app.inject({
      method: "GET",
      url: "/api/auth/me",
    });
    expect(unauth.statusCode).toBe(401);

    const invalidToken = await app.inject({
      method: "GET",
      url: "/api/auth/me",
      headers: { authorization: "Bearer invalid.jwt.token" },
    });
    expect(invalidToken.statusCode).toBe(401);

    const regA = await app.inject({
      method: "POST",
      url: "/api/auth/register",
      payload: { email: "a@example.com", password: "password1", name: "User A" },
    });
    const regB = await app.inject({
      method: "POST",
      url: "/api/auth/register",
      payload: { email: "b@example.com", password: "password2", name: "User B" },
    });

    const meA = await app.inject({
      method: "GET",
      url: "/api/auth/me",
      headers: { authorization: `Bearer ${regA.json().accessToken}` },
    });
    expect(meA.statusCode).toBe(200);
    expect(meA.json().user.email).toBe("a@example.com");

    const meB = await app.inject({
      method: "GET",
      url: "/api/auth/me",
      headers: { authorization: `Bearer ${regB.json().accessToken}` },
    });
    expect(meB.statusCode).toBe(200);
    expect(meB.json().user.email).toBe("b@example.com");

    await app.close();
  });

  it("rotates refresh token and rejects old refresh token after rotation", async () => {
    const app = buildApp();
    const reg = await app.inject({
      method: "POST",
      url: "/api/auth/register",
      payload: {
        email: "rotate@example.com",
        password: "password123",
        name: "Rotate",
      },
    });
    const oldRefreshToken: string = reg.json().refreshToken;

    const refreshed = await app.inject({
      method: "POST",
      url: "/api/auth/refresh",
      payload: { refreshToken: oldRefreshToken },
    });
    expect(refreshed.statusCode).toBe(200);
    const { accessToken: newAccess, refreshToken: newRefresh } = refreshed.json();
    expect(typeof newAccess).toBe("string");
    expect(typeof newRefresh).toBe("string");
    expect(newRefresh).not.toBe(oldRefreshToken);

    const replay = await app.inject({
      method: "POST",
      url: "/api/auth/refresh",
      payload: { refreshToken: oldRefreshToken },
    });
    expect(replay.statusCode).toBe(401);

    const secondRefresh = await app.inject({
      method: "POST",
      url: "/api/auth/refresh",
      payload: { refreshToken: newRefresh },
    });
    expect(secondRefresh.statusCode).toBe(200);

    await app.close();
  });

  it("logs out and revokes the refresh token", async () => {
    const app = buildApp();
    const reg = await app.inject({
      method: "POST",
      url: "/api/auth/register",
      payload: {
        email: "logout@example.com",
        password: "password123",
        name: "Logout",
      },
    });
    const refreshToken: string = reg.json().refreshToken;

    const logoutRes = await app.inject({
      method: "POST",
      url: "/api/auth/logout",
      payload: { refreshToken },
    });
    expect(logoutRes.statusCode).toBe(200);

    const refreshAfterLogout = await app.inject({
      method: "POST",
      url: "/api/auth/refresh",
      payload: { refreshToken },
    });
    expect(refreshAfterLogout.statusCode).toBe(401);

    await app.close();
  });
});

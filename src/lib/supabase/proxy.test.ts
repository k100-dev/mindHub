import { afterEach, beforeEach, expect, test, vi } from "vitest";
import { NextRequest } from "next/server";

const mocks = vi.hoisted(() => ({ getUser: vi.fn(), createServerClient: vi.fn() }));
vi.mock("@supabase/ssr", () => ({ createServerClient: mocks.createServerClient }));
import { updateSession } from "./proxy";

beforeEach(() => {
  vi.stubEnv("NEXT_PUBLIC_SUPABASE_URL", "");
  vi.stubEnv("NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY", "");
  vi.stubEnv("NEXT_PUBLIC_SUPABASE_ANON_KEY", "");
  mocks.createServerClient.mockReset().mockReturnValue({ auth: { getUser: mocks.getUser } });
  mocks.getUser.mockReset().mockResolvedValue({ data: { user: null } });
});
afterEach(() => vi.unstubAllEnvs());

test("sem configuração, mantém a página e a consulta de destino ao exigir login", async () => {
  const response = await updateSession(new NextRequest("https://mindhub.test/hub/agendar?date=2026-12-05"));
  expect(response.status).toBe(307);
  const destination = new URL(response.headers.get("location")!);
  expect(destination.pathname).toBe("/entrar");
  expect(destination.searchParams.get("next")).toBe("/hub/agendar?date=2026-12-05");
  expect(mocks.createServerClient).not.toHaveBeenCalled();
});

test("a página privada de horários exige sessão antes de consultar o perfil", async () => {
  const response = await updateSession(new NextRequest("https://mindhub.test/p/profissional/horarios"));
  expect(response.status).toBe(307);
  expect(new URL(response.headers.get("location")!).searchParams.get("next")).toBe("/p/profissional/horarios");
});

test("APIs continuam sob autorização das rotas e não redirecionam para HTML", async () => {
  const response = await updateSession(new NextRequest("https://mindhub.test/api/patients"));
  expect(response.headers.get("location")).toBeNull();
  expect(response.headers.get("Cache-Control")).toBe("private, no-store");
});

test("redirecionamento anônimo conserva os cookies renovados pelo Supabase", async () => {
  vi.stubEnv("NEXT_PUBLIC_SUPABASE_URL", "https://example.supabase.co");
  vi.stubEnv("NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY", "test-public-key");
  mocks.createServerClient.mockImplementation((_url, _key, options) => ({ auth: { getUser: async () => {
    options.cookies.setAll([{ name: "session-test", value: "updated", options: { httpOnly: true } }]);
    return { data: { user: null } };
  } } }));
  const response = await updateSession(new NextRequest("https://mindhub.test/p/profissional/horarios"));
  expect(response.status).toBe(307);
  expect(response.cookies.get("session-test")?.value).toBe("updated");
});

test("sessão existente segue para a autorização do servidor", async () => {
  vi.stubEnv("NEXT_PUBLIC_SUPABASE_URL", "https://example.supabase.co");
  vi.stubEnv("NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY", "test-public-key");
  mocks.getUser.mockResolvedValue({ data: { user: { id: "patient-test" } } });
  const response = await updateSession(new NextRequest("https://mindhub.test/hub/agendar"));
  expect(response.headers.get("location")).toBeNull();
  expect(mocks.getUser).toHaveBeenCalledOnce();
});

import { beforeEach, expect, test, vi } from "vitest";

const mocks = vi.hoisted(() => ({ invite: vi.fn(), rpc: vi.fn() }));
vi.mock("@/lib/authz", () => ({ requireActivePsychologist: async () => ({ user: { id: "professional" } }) }));
vi.mock("@/lib/supabase/admin", () => ({ createAdminClient: () => ({ auth: { admin: { inviteUserByEmail: mocks.invite } }, rpc: mocks.rpc }) }));
import { POST } from "./route";

beforeEach(() => {
  mocks.invite.mockReset().mockResolvedValue({ data: { user: { id: "patient" } }, error: null });
  mocks.rpc.mockReset();
});
const request = () => new Request("https://mindhub.test/api/patients", { method: "POST", body: JSON.stringify({ name: "Paciente Teste", email: "teste@example.test", phone: "43999991234" }) });

test("convite de conta pendente com vínculo existente informa conflito, sem alegar indisponibilidade", async () => {
  mocks.rpc.mockResolvedValue({ data: null, error: { code: "23505" } });
  const response = await POST(request());
  expect(response.status).toBe(409);
  expect((await response.json()).error.message).toContain("já possui vínculo");
});

test("falha do provedor não é apresentada como e-mail duplicado", async () => {
  mocks.invite.mockResolvedValue({ data: { user: null }, error: { code: "unexpected_failure", status: 500 } });
  const response = await POST(request());
  expect(response.status).toBe(503);
  expect(mocks.rpc).not.toHaveBeenCalled();
});

test("falha após envio informa que o convite foi enviado e que a conta foi preservada", async () => {
  mocks.rpc.mockResolvedValue({ data: null, error: { code: "P0001" } });
  const response = await POST(request());
  expect(response.status).toBe(503);
  expect((await response.json()).error.message).toContain("A conta de acesso foi preservada");
});

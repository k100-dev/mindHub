import { describe, expect, it } from "vitest";
import { patientRegistrationSchema, patientUpdateSchema, phone } from "./validation";
describe("cadastro de paciente", () => {
  it("aceita telefone brasileiro formatado e normaliza para armazenamento", () => {
    expect(phone.parse("(43) 99999-1234")).toBe("+5543999991234");
    expect(phone.parse("+55 43 3333-1234")).toBe("+554333331234");
    expect(phone.safeParse("123").success).toBe(false);
  });
  it("recusa confirmação divergente no servidor", () => {
    const input = { name: "Paciente Teste", email: "teste@example.com", phone: "(43) 99999-1234", password: "UmaSenhaLonga123", confirmation: "OutraSenhaLonga" };
    expect(patientRegistrationSchema.safeParse(input).success).toBe(false);
    expect(patientRegistrationSchema.safeParse({ ...input, confirmation: input.password }).success).toBe(true);
  });
  it("distingue remover nascimento de não alterar e recusa campos não editáveis", () => {
    expect(patientUpdateSchema.parse({ birthDate: null })).toEqual({ birthDate: null });
    expect(patientUpdateSchema.parse({ name: "Ana Teste" })).toEqual({ name: "Ana Teste" });
    expect(patientUpdateSchema.safeParse({ email: "outro@example.com" }).success).toBe(false);
    expect(patientUpdateSchema.safeParse({}).success).toBe(false);
  });
});

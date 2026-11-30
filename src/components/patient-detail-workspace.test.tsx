import { afterEach, expect, test, vi } from "vitest";
import { cleanup, render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { PatientDetailWorkspace } from "./patient-detail-workspace";

afterEach(() => { cleanup(); vi.unstubAllGlobals(); });

test("permite remover a data de nascimento sem reapresentar o valor anterior", async () => {
  let birthDate: string | null = "1995-05-12";
  const fetchMock = vi.fn(async (url: string, init?: RequestInit) => {
    if (init?.method === "PATCH") {
      const changes = JSON.parse(String(init.body));
      if ("birthDate" in changes) birthDate = changes.birthDate;
      return Response.json({ updated: true });
    }
    if (url.endsWith("/notes")) return Response.json({ notes: [] });
    return Response.json({ patient: { name: "Ana Teste", phone: "+5543999991234", birth_date: birthDate, status: "ATIVO", relationship: { status: "ATIVO" } }, appointments: [] });
  });
  vi.stubGlobal("fetch", fetchMock);
  const user = userEvent.setup();
  render(<PatientDetailWorkspace id="patient-test" />);
  const birthInput = await screen.findByLabelText("Data de nascimento");
  await user.clear(birthInput);
  await user.click(screen.getByRole("button", { name: "Salvar dados" }));
  await screen.findByText("Dados do paciente atualizados.");
  const patch = fetchMock.mock.calls.find(([, init]) => init?.method === "PATCH");
  expect(JSON.parse(String(patch?.[1]?.body))).toMatchObject({ birthDate: null });
  expect(screen.queryByText("12/05/1995")).not.toBeInTheDocument();
});

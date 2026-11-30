import { jsonError } from "@/lib/api";
import { requireActivePsychologist } from "@/lib/authz";
import { createAdminClient } from "@/lib/supabase/admin";

export async function POST(_: Request, { params }: RouteContext<"/api/patients/[id]/deactivate">) {
  const auth = await requireActivePsychologist();
  if (!auth) return jsonError("Acesso restrito.", 403);
  const { id } = await params;
  const admin = createAdminClient();
  if (!admin) return jsonError("Serviço de pacientes temporariamente indisponível.", 503);
  const { error } = await admin.rpc("set_patient_relationship_status", { p_professional: auth.user.id, p_patient: id, p_status: "INATIVO" });
  if (error?.message === "NOT_FOUND") return jsonError("Paciente não encontrado.", 404);
  if (error?.message === "UNCHANGED_STATUS") return jsonError("Paciente já está inativo.", 409);
  if (error) return jsonError("Não foi possível inativar o paciente.", 500);
  return Response.json({ status: "INATIVO" });
}

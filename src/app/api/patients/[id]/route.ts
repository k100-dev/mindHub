import { handleRouteError, jsonError } from "@/lib/api";
import { requireActivePsychologist } from "@/lib/authz";
import { createAdminClient } from "@/lib/supabase/admin";
import { patientUpdateSchema } from "@/lib/validation";

async function scopedPatient(psychologistId: string, patientId: string) {
  const admin = createAdminClient();
  if (!admin) return { admin: null, link: null };
  const { data: link } = await admin.from("psychologist_patients").select("id,status,patient_id").eq("psychologist_id", psychologistId).eq("patient_id", patientId).maybeSingle();
  return { admin, link };
}

export async function GET(_: Request, { params }: RouteContext<"/api/patients/[id]">) {
  const auth = await requireActivePsychologist();
  if (!auth) return jsonError("Acesso restrito.", 403);
  const { id } = await params;
  const { admin, link } = await scopedPatient(auth.user.id, id);
  if (!admin) return jsonError("Supabase administrativo não configurado.", 503);
  if (!link) return jsonError("Paciente não encontrado.", 404);
  const results = await Promise.all([
    admin.from("profiles").select("name,phone").eq("user_id", id).single(),
    admin.from("patient_profiles").select("birth_date,status").eq("user_id", id).single(),
    admin.from("appointments").select("id,starts_at,status").eq("psychologist_id", auth.user.id).eq("patient_id", id).order("starts_at", { ascending: false }).limit(50),
  ]);
  if (results.some((result) => result.error)) return jsonError("Não foi possível carregar o paciente. Tente novamente.", 503);
  const [{ data: profile }, { data: patient }, { data: appointments }] = results;
  return Response.json({ patient: { ...profile, ...patient, relationship: link }, appointments: appointments ?? [] });
}

export async function PATCH(request: Request, { params }: RouteContext<"/api/patients/[id]">) {
  try {
    const auth = await requireActivePsychologist();
    if (!auth) return jsonError("Acesso restrito.", 403);
    const { id } = await params;
    const { admin, link } = await scopedPatient(auth.user.id, id);
    if (!admin) return jsonError("Supabase administrativo não configurado.", 503);
    if (!link) return jsonError("Paciente não encontrado.", 404);
    const input = patientUpdateSchema.parse(await request.json());
    const { error } = await admin.rpc("update_patient_administration", { p_professional: auth.user.id, p_patient: id, p_changes: input });
    if (error) return jsonError("Não foi possível salvar os dados do paciente.", 500);
    return Response.json({ updated: true });
  } catch (error) {
    return handleRouteError(error);
  }
}

import { handleRouteError, jsonError } from "@/lib/api";
import { requireActivePsychologist } from "@/lib/authz";
import { createAdminClient } from "@/lib/supabase/admin";
import { patientSchema } from "@/lib/validation";

export async function GET(request: Request) {
  const auth = await requireActivePsychologist();
  if (!auth) return jsonError("Acesso restrito a psicóloga ativa.", 403);
  const admin = createAdminClient();
  if (!admin) return jsonError("Supabase administrativo não configurado.", 503);
  const q = new URL(request.url).searchParams.get("q")?.trim().toLowerCase();
  const { data: links, error } = await admin
    .from("psychologist_patients")
    .select("id,status,created_at,patient_id")
    .eq("psychologist_id", auth.user.id)
    .order("created_at", { ascending: false });
  if (error) return jsonError("Não foi possível listar pacientes.", 500);
  const patientIds = (links ?? []).map((item) => item.patient_id);
  const profileResults = patientIds.length ? await Promise.all([
    admin.from("profiles").select("user_id,name,phone").in("user_id", patientIds),
    admin.from("patient_profiles").select("user_id,birth_date").in("user_id", patientIds),
  ]) : [{ data: [], error: null }, { data: [], error: null }];
  if (profileResults.some((result) => result.error)) return jsonError("Não foi possível carregar os dados dos pacientes.", 503);
  const [{ data: profiles }, { data: patientProfiles }] = profileResults;
  const { data: appointments, error: appointmentsError } = patientIds.length ? await admin.from("appointments").select("patient_id").eq("psychologist_id", auth.user.id).in("patient_id", patientIds) : { data: [], error: null };
  if (appointmentsError) return jsonError("Não foi possível carregar o histórico dos pacientes.", 503);
  const patients = (links ?? []).map((link) => ({
    ...link,
    profile: profiles?.find((profile) => profile.user_id === link.patient_id),
    patientProfile: patientProfiles?.find((profile) => profile.user_id === link.patient_id),
    appointments: appointments?.filter((appointment) => appointment.patient_id === link.patient_id).length ?? 0,
  }));
  const filtered = q ? patients.filter((item) => JSON.stringify(item).toLowerCase().includes(q)) : patients;
  return Response.json({ patients: filtered });
}

export async function POST(request: Request) {
  try {
    const auth = await requireActivePsychologist();
    if (!auth) return jsonError("Acesso restrito a psicóloga ativa.", 403);
    const admin = createAdminClient();
    if (!admin) return jsonError("Supabase administrativo não configurado.", 503);
    const input = patientSchema.parse(await request.json());
    const { data: created, error: authError } = await admin.auth.admin.inviteUserByEmail(input.email, {
      redirectTo: `${new URL(request.url).origin}/auth/atualizar-senha`,
      data: { role: "PATIENT", name: input.name, phone: input.phone, invited: true },
    });
    if (authError || !created.user) {
      if (authError?.code === "email_exists" || authError?.code === "user_already_exists") return jsonError("Este e-mail já está cadastrado.", 409);
      return jsonError("Não foi possível enviar o convite. Tente novamente em instantes.", authError?.status === 429 ? 429 : 503);
    }
    const { data: link, error } = await admin.rpc("complete_patient_invitation", { p_professional: auth.user.id, p_patient: created.user.id, p_name: input.name, p_phone: input.phone, p_birth_date: input.birthDate ?? null });
    if (error?.code === "23505") return jsonError("Este paciente já possui vínculo com você. Consulte o cadastro existente.", 409);
    if (error || !link) return jsonError("O convite foi enviado, mas o vínculo não foi concluído. A conta de acesso foi preservada. Tente novamente antes de ativar o acesso do paciente.", 503);
    return Response.json({ patient: { id: created.user.id, relationshipId: link.id }, invitationSent: true }, { status: 201 });
  } catch (error) {
    return handleRouteError(error);
  }
}

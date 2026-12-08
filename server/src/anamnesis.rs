//! The anamnesis's words (8 Dec 2026 redesign): Portuguese/English labels for the keys the app stores, and the
//! label/value lines that the clinical-record export and the assistant read. The app has the same lists in
//! `src/lib/anamnesis.ts`; a key the server doesn't know is shown as written (that's how "Outro…" chips are kept).
//!
//! Shape: the old columns stay (main_complaint, history, medication, medical_history, goals, regions, red_flags),
//! plus `template` ("adult" | "child") and `details`, a flat JSON object (keys in `DETAIL_TEXT` and the lists below).
//! Regions may carry pain_now/pain_worst/pain_best (0–10), pattern ("constant" | "intermittent") and spreads.
//! red_flags = the questions answered Sim; details.flags_no = those answered Não; anything else wasn't asked.

use serde_json::Value;

type T2 = (&'static str, &'static str);

fn find(list: &[(&str, T2)], k: &str, en: bool) -> Option<&'static str> {
    list.iter().find(|x| x.0 == k).map(|x| if en { x.1 .1 } else { x.1 .0 })
}

pub const REGIONS: &[(&str, T2)] = &[
    ("head", ("Cabeça e mandíbula", "Head and jaw")), ("cervical", ("Coluna cervical", "Cervical spine")),
    ("thoracic", ("Coluna dorsal", "Thoracic spine")), ("ribs", ("Grelha costal", "Ribs")), ("lumbar", ("Coluna lombar", "Lumbar spine")),
    ("pelvis", ("Pelve e sacroilíaca", "Pelvis and sacroiliac")),
    ("shoulder_r", ("Ombro direito", "Right shoulder")), ("shoulder_l", ("Ombro esquerdo", "Left shoulder")),
    ("elbow_r", ("Cotovelo direito", "Right elbow")), ("elbow_l", ("Cotovelo esquerdo", "Left elbow")),
    ("wrist_r", ("Punho e mão direitos", "Right wrist and hand")), ("wrist_l", ("Punho e mão esquerdos", "Left wrist and hand")),
    ("hip_r", ("Anca direita", "Right hip")), ("hip_l", ("Anca esquerda", "Left hip")),
    ("knee_r", ("Joelho direito", "Right knee")), ("knee_l", ("Joelho esquerdo", "Left knee")),
    ("ankle_r", ("Tornozelo e pé direitos", "Right ankle and foot")), ("ankle_l", ("Tornozelo e pé esquerdos", "Left ankle and foot")),
    // Before 8 Dec 2026 (no side): still shown, no longer offered.
    ("wrist_hand", ("Punho e mão", "Wrist and hand")), ("hip", ("Anca", "Hip")), ("ankle_foot", ("Tornozelo e pé", "Ankle and foot")),
];
pub const SYMPTOMS: &[(&str, T2)] = &[
    ("pain", ("Dor", "Pain")), ("stiffness", ("Rigidez", "Stiffness")), ("weakness", ("Fraqueza", "Weakness")),
    ("tingling", ("Formigueiro", "Tingling")), ("numbness", ("Dormência", "Numbness")), ("burning", ("Ardor", "Burning")),
    ("swelling", ("Edema", "Swelling")), ("instability", ("Instabilidade", "Instability")), ("locking", ("Bloqueio", "Locking")),
    ("clicking", ("Estalidos", "Clicking")), ("cramps", ("Cãibras", "Cramps")),
];
pub const RED_FLAGS: &[(&str, T2)] = &[
    ("weight_loss", ("Perda de peso sem explicação", "Unexplained weight loss")), ("fever", ("Febre", "Fever")),
    ("unwell", ("Mal-estar geral", "Feeling generally unwell")),
    ("night_pain", ("Dor noturna constante, que não muda com a posição", "Constant night pain that doesn't change with position")),
    ("cancer", ("História de cancro", "History of cancer")), ("trauma", ("Trauma recente ou queda", "Recent trauma or fall")),
    ("cauda", ("Alterações na bexiga ou intestino, ou dormência na zona da sela", "Bladder or bowel changes, or saddle numbness")),
    ("neuro", ("Fraqueza ou dormência a piorar", "Worsening weakness or numbness")),
    ("vbi", ("Tonturas, visão dupla, dificuldade em falar ou engolir", "Dizziness, double vision, trouble speaking or swallowing")),
    ("steroids", ("Corticoides durante muito tempo", "Long-term steroids")),
    ("first_over50", ("Primeiro episódio depois dos 50 anos", "First episode after age 50")),
];
pub const WORSE: &[(&str, T2)] = &[
    ("sitting", ("Sentado", "Sitting")), ("standing", ("De pé", "Standing")), ("walking", ("Andar", "Walking")),
    ("running", ("Correr", "Running")), ("bending", ("Dobrar-se", "Bending")), ("lifting", ("Pegar em pesos", "Lifting")),
    ("stairs", ("Escadas", "Stairs")), ("reaching", ("Elevar o braço", "Reaching up")), ("driving", ("Conduzir", "Driving")),
    ("computer", ("Computador", "Computer work")), ("lying", ("Deitado", "Lying down")), ("looking_up", ("Olhar para cima", "Looking up")),
    ("coughing", ("Tossir ou espirrar", "Coughing or sneezing")),
];
pub const BETTER: &[(&str, T2)] = &[
    ("rest", ("Repouso", "Rest")), ("heat", ("Calor", "Heat")), ("ice", ("Gelo", "Ice")), ("movement", ("Movimento", "Movement")),
    ("position", ("Mudar de posição", "Changing position")), ("stretching", ("Alongar", "Stretching")),
    ("massage", ("Massagem", "Massage")), ("medication", ("Medicação", "Medication")),
];
pub const CONDITIONS: &[(&str, T2)] = &[
    ("diabetes", ("Diabetes", "Diabetes")), ("hypertension", ("Hipertensão", "High blood pressure")), ("heart", ("Doença cardíaca", "Heart disease")),
    ("respiratory", ("Doença respiratória", "Lung disease")), ("osteoporosis", ("Osteoporose", "Osteoporosis")),
    ("rheumatic", ("Doença reumática", "Rheumatic disease")), ("thyroid", ("Doença da tiroide", "Thyroid disease")),
    ("neurological", ("Doença neurológica", "Neurological disease")), ("cancer", ("Cancro, atual ou passado", "Cancer, now or before")),
    ("anticoagulants", ("Toma anticoagulantes", "Takes blood thinners")), ("pregnancy", ("Gravidez", "Pregnancy")),
];
pub const PSYCHO: &[(&str, T2)] = &[
    ("stress", ("Stress", "Stress")), ("poor_sleep", ("Dorme mal", "Sleeps badly")), ("low_mood", ("Humor em baixo", "Low mood")),
    ("anxiety", ("Ansiedade", "Anxiety")), ("fear", ("Medo de se mexer", "Afraid to move")),
    ("catastrophising", ("Pensa no pior", "Expects the worst")), ("work", ("Problemas no trabalho", "Problems at work")),
    ("sick_leave", ("De baixa", "On sick leave")), ("claim", ("Processo de seguro ou tribunal", "Insurance or court claim")),
];
const CHOICES: &[(&str, &[(&str, T2)])] = &[
    ("course", &[("better", ("A melhorar", "Getting better")), ("same", ("Igual", "The same")), ("worse", ("A piorar", "Getting worse")), ("varies", ("Varia", "It varies"))]),
    ("worst_time", &[("morning", ("Pior de manhã", "Worst in the morning")), ("evening", ("Pior ao fim do dia", "Worst in the evening")), ("night", ("Pior à noite", "Worst at night")), ("same", ("Igual todo o dia", "The same all day"))]),
    ("irritability", &[("low", ("Baixa", "Low")), ("moderate", ("Moderada", "Moderate")), ("high", ("Alta", "High"))]),
    ("dominance", &[("right", ("Destro", "Right-handed")), ("left", ("Esquerdino", "Left-handed")), ("both", ("Ambidestro", "Both hands"))]),
    ("smoking", &[("no", ("Não fuma", "Doesn't smoke")), ("yes", ("Fuma", "Smokes")), ("former", ("Ex-fumador", "Used to smoke"))]),
    ("alcohol", &[("no", ("Não bebe", "Doesn't drink")), ("occasional", ("Bebe às vezes", "Drinks occasionally")), ("regular", ("Bebe com regularidade", "Drinks regularly"))]),
];

/// Labels of the free-text details, in reading order (child-only ones are marked with the template's words).
pub const DETAIL_TEXT: &[(&str, T2)] = &[
    ("referred_by", ("Encaminhado por", "Referred by")), ("concern", ("Preocupação da família ou da escola", "Concern of the family or school")),
    ("previous", ("Episódios anteriores", "Earlier episodes")), ("behaviour_notes", ("Notas sobre os sintomas", "Notes on the symptoms")),
    ("limits", ("O que custa fazer", "What's hard to do")), ("profession", ("Profissão", "Occupation")), ("school", ("Escola ou instituição", "School or institution")),
    ("surgeries", ("Cirurgias", "Surgery")), ("allergies", ("Alergias", "Allergies")),
    ("psycho_notes", ("Crenças e contexto", "Beliefs and context")), ("activity", ("Atividade física", "Physical activity")),
    ("birth", ("Gravidez e parto", "Pregnancy and birth")), ("milestones", ("Desenvolvimento motor", "Motor development")),
    ("imaging", ("Exames", "Imaging and tests")), ("previous_care", ("Tratamentos anteriores", "Earlier treatment")),
    ("impression", ("Impressão clínica", "Clinical impression")),
];

pub fn region(k: &str, en: bool) -> String { find(REGIONS, k, en).map(String::from).unwrap_or_else(|| k.to_string()) }
pub fn symptom(k: &str, en: bool) -> String { find(SYMPTOMS, k, en).map(String::from).unwrap_or_else(|| k.to_string()) }
pub fn red_flag(k: &str, en: bool) -> String { find(RED_FLAGS, k, en).map(String::from).unwrap_or_else(|| k.to_string()) }

fn s(v: &Value, k: &str) -> String { v.get(k).and_then(Value::as_str).unwrap_or("").trim().to_string() }
fn list(v: &Value, k: &str, words: &[(&str, T2)], en: bool) -> String {
    v.get(k).and_then(Value::as_array).map(|a| a.iter().filter_map(Value::as_str)
        .map(|x| find(words, x, en).map(String::from).unwrap_or_else(|| x.to_string())).collect::<Vec<_>>().join(", ")).unwrap_or_default()
}
fn choice(v: &Value, k: &str, en: bool) -> String {
    let val = s(v, k);
    CHOICES.iter().find(|c| c.0 == k).and_then(|c| find(c.1, &val, en)).map(String::from).unwrap_or(val)
}

/// "Coluna cervical: dor, rigidez · agora 4, pior 7, melhor 2 · intermitente · irradia para a omoplata. Notes"
pub fn region_line(r: &Value, en: bool) -> (String, String) {
    let mut parts = vec![list(r, "symptoms", SYMPTOMS, en)];
    let n = |k: &str| r.get(k).and_then(Value::as_i64);
    let pain: Vec<String> = [("pain_now", "agora", "now"), ("pain_worst", "pior", "worst"), ("pain_best", "melhor", "best")].iter()
        .filter_map(|(k, pt, e)| n(k).map(|x| format!("{} {x}", if en { e } else { pt }))).collect();
    if !pain.is_empty() { parts.push(format!("{} {}", if en { "pain" } else { "dor" }, pain.join(", "))); }
    match s(r, "pattern").as_str() {
        "constant" => parts.push((if en { "constant" } else { "constante" }).into()),
        "intermittent" => parts.push((if en { "comes and goes" } else { "intermitente" }).into()),
        _ => {}
    }
    let sp = s(r, "spreads");
    if !sp.is_empty() { parts.push(format!("{} {sp}", if en { "spreads to" } else { "irradia para" })); }
    let mut text = parts.into_iter().filter(|x| !x.is_empty()).collect::<Vec<_>>().join(" · ");
    let notes = s(r, "notes");
    if !notes.is_empty() { text = if text.is_empty() { notes } else { format!("{text}. {notes}") }; }
    (region(&s(r, "region"), en), text)
}

/// Every filled part of the anamnesis as (label, value), in the app's order. Empty parts are left out.
pub fn lines(an: &Value, en: bool) -> Vec<(String, String)> {
    let d = an.get("details").cloned().unwrap_or(Value::Null);
    let child = s(an, "template") == "child";
    let mut out: Vec<(String, String)> = Vec::new();
    let mut push = |label: &str, val: String| if !val.trim().is_empty() { out.push((label.to_string(), val)) };
    let l = |pt: &'static str, e: &'static str| if en { e } else { pt };
    let dt = |k: &str| find(DETAIL_TEXT, k, en).unwrap_or("");
    if child { push(l("Modelo", "Template"), l("Criança", "Child").into()); }
    push(l("Queixa principal", "Main complaint"), s(an, "main_complaint"));
    if child { push(dt("referred_by"), s(&d, "referred_by")); push(dt("concern"), s(&d, "concern")); }
    push(l("Início e história", "Onset and history"), s(an, "history"));
    push(l("Evolução", "Course"), choice(&d, "course", en));
    push(dt("previous"), s(&d, "previous"));
    for r in an.get("regions").and_then(Value::as_array).cloned().unwrap_or_default() {
        let (k, v) = region_line(&r, en);
        push(&k, if v.is_empty() { "—".into() } else { v });
    }
    push(l("Piora com", "Worse with"), list(&d, "worse", WORSE, en));
    push(l("Alivia com", "Better with"), list(&d, "better", BETTER, en));
    push(l("Ao longo do dia", "Through the day"), choice(&d, "worst_time", en));
    push(l("Irritabilidade", "Irritability"), choice(&d, "irritability", en));
    push(dt("behaviour_notes"), s(&d, "behaviour_notes"));
    push(dt("limits"), s(&d, "limits"));
    push(if child { l("Objetivos da família ou da escola", "Goals of the family or school") } else { l("Objetivos", "Goals") }, s(an, "goals"));
    if child { push(dt("school"), s(&d, "school")); } else {
        push(dt("profession"), s(&d, "profession"));
        push(l("Mão dominante", "Dominant hand"), choice(&d, "dominance", en));
    }
    push(l("Doenças", "Conditions"), list(&d, "conditions", CONDITIONS, en));
    push(l("Antecedentes", "Medical history"), s(an, "medical_history"));
    push(dt("surgeries"), s(&d, "surgeries"));
    push(l("Medicação", "Medication"), s(an, "medication"));
    push(dt("allergies"), s(&d, "allergies"));
    let yes: Vec<String> = an.get("red_flags").and_then(Value::as_array).map(|a| a.iter().filter_map(Value::as_str).map(|k| red_flag(k, en)).collect()).unwrap_or_default();
    let no = d.get("flags_no").and_then(Value::as_array).map(|a| a.len()).unwrap_or(0);
    if !yes.is_empty() { push(l("Sinais de alerta", "Red flags"), yes.join(", ")); }
    else if no > 0 { push(l("Sinais de alerta", "Red flags"), if en { format!("{no} asked, none positive") } else { format!("{no} perguntados, nenhum positivo") }); }
    push(l("Fatores psicossociais", "Psychosocial factors"), list(&d, "psycho", PSYCHO, en));
    push(dt("psycho_notes"), s(&d, "psycho_notes"));
    if child { push(dt("birth"), s(&d, "birth")); push(dt("milestones"), s(&d, "milestones")); } else {
        push(dt("activity"), s(&d, "activity"));
        push(l("Tabaco", "Smoking"), choice(&d, "smoking", en));
        push(l("Álcool", "Alcohol"), choice(&d, "alcohol", en));
    }
    push(dt("imaging"), s(&d, "imaging"));
    push(dt("previous_care"), s(&d, "previous_care"));
    push(dt("impression"), s(&d, "impression"));
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn old_and_new_shapes_read() {
        let old = json!({ "main_complaint": "Cervicalgia", "regions": [{ "region": "hip", "symptoms": ["pain"], "notes": "" }], "red_flags": ["neuro"] });
        let l = lines(&old, false);
        assert!(l.contains(&("Queixa principal".into(), "Cervicalgia".into())));
        assert!(l.contains(&("Anca".into(), "Dor".into())));
        assert!(l.contains(&("Sinais de alerta".into(), "Fraqueza ou dormência a piorar".into())));
        let new = json!({ "template": "child", "main_complaint": "Marcha em pontas", "regions": [{ "region": "ankle_r", "symptoms": [], "notes": "",
            "pain_now": 2, "pattern": "intermittent", "spreads": "" }], "red_flags": [],
            "details": { "flags_no": ["fever", "trauma"], "worse": ["running", "Saltar"], "school": "Escola Básica n.º 2", "profession": "x", "course": "better" } });
        let l = lines(&new, false);
        assert!(l.contains(&("Tornozelo e pé direitos".into(), "dor agora 2 · intermitente".into())));
        assert!(l.contains(&("Piora com".into(), "Correr, Saltar".into())));
        assert!(l.contains(&("Escola ou instituição".into(), "Escola Básica n.º 2".into())));
        assert!(!l.iter().any(|x| x.0 == "Profissão"), "a child's file shows school, not occupation");
        assert!(l.contains(&("Sinais de alerta".into(), "2 perguntados, nenhum positivo".into())));
        assert!(l.contains(&("Evolução".into(), "A melhorar".into())));
    }
}

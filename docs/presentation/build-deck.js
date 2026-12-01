// Builds docs/presentation/technical-exercise-v4.pptx (pptxgenjs, structured theme + layouts).
//   node build-deck.js            (needs pptxgenjs; see docs/presentation/README.md)
// Numbers come from security/evidence/*.txt (2026-11-28, 2026-12-01) and docs/wiz-technical-exercise-final-assessment.md.
const pptxgen = require("pptxgenjs");
const path = require("path");
const { applyTheme } = require(process.env.APPLY_THEME || "/skill/scripts/apply_theme.js");

const OUT = path.join(__dirname, "technical-exercise-v4.pptx");

const THEME = {
  name: "Technical Exercise",
  headFontFace: "Arial",
  bodyFontFace: "Calibri",
  colors: {
    dk1: "141821", // ink
    lt1: "FFFFFF",
    dk2: "2B3240", // slate
    lt2: "EEF1F4", // mist
    accent1: "0E9F92", // teal  - controls / good
    accent2: "D9482B", // vermilion - weaknesses / risk
    accent3: "B07A12", // amber (dark enough for text on white) - caution / gaps
    accent4: "6A55E0", // violet - pipelines
    accent5: "6B7280", // muted grey
    accent6: "2E9E4F", // green - pass
    hlink: "0E9F92",
    folHlink: "6A55E0",
  },
};
const HEX = THEME.colors;

const pres = new pptxgen();
pres.layout = "LAYOUT_WIDE"; // 13.333 x 7.5 in
pres.title = "Technical Exercise v4: Tasky on AWS";
pres.author = "Raja";
pres.subject = "Cloud infrastructure, DevSecOps and security controls";
pres.theme = { headFontFace: THEME.headFontFace, bodyFontFace: THEME.bodyFontFace };
const C = pres.SchemeColor;

const W = 13.333;
const M = 0.6; // margin

// ---------------------------------------------------------------- layouts
pres.defineSlideMaster({
  title: "DARK_TITLE",
  background: { color: HEX.dk1 },
  objects: [
    { placeholder: { options: { name: "title", type: "title", x: M, y: 2.3, w: W - 2 * M, h: 1.6, fontSize: 44, bold: true, color: C.background1, valign: "bottom", align: "left", margin: 0 }, text: "" } },
    { placeholder: { options: { name: "body", type: "body", x: M, y: 4.1, w: W - 2 * M, h: 1.4, fontSize: 20, color: "C9CED6", valign: "top", align: "left", margin: 0 }, text: "" } },
  ],
});
pres.defineSlideMaster({
  title: "CONTENT",
  background: { color: HEX.lt1 },
  margin: [0.5, M, 0.6, M],
  slideNumber: { x: W - 1.0, y: 7.0, w: 0.5, h: 0.3, fontSize: 10, color: C.accent5, align: "right" },
  objects: [
    { placeholder: { options: { name: "title", type: "title", x: M, y: 0.35, w: W - 2 * M, h: 0.85, fontSize: 32, bold: true, color: C.text1, valign: "middle", align: "left", margin: 0 }, text: "" } },
    { text: { text: "Technical Exercise v4 · Tasky on AWS", options: { x: M, y: 7.0, w: 6, h: 0.3, fontSize: 10, color: HEX.accent5, margin: 0 } } },
  ],
});

// ---------------------------------------------------------------- helpers
const T = (o) => Object.assign({ isTextBox: true, margin: 0, valign: "top" }, o);
let objN = 0;
const name = (p) => `${p}-${++objN}`;

function card(slide, x, y, w, h, { head, body, accent = C.accent1, fill = C.background2, headSize = 16, bodySize = 15 }) {
  slide.addShape(pres.shapes.ROUNDED_RECTANGLE, { x, y, w, h, rectRadius: 0.08, fill: { color: fill }, line: { color: fill }, objectName: name("card") });
  slide.addShape(pres.shapes.OVAL, { x: x + 0.25, y: y + 0.27, w: 0.22, h: 0.22, fill: { color: accent }, line: { color: accent }, objectName: name("dot") });
  slide.addText(head, T({ x: x + 0.6, y: y + 0.18, w: w - 0.8, h: 0.42, fontSize: headSize, bold: true, color: C.text1, objectName: name("card-head") }));
  if (body) slide.addText(body, T({ x: x + 0.25, y: y + 0.7, w: w - 0.5, h: h - 0.85, fontSize: bodySize, color: C.text2, objectName: name("card-body") }));
}

function stat(slide, x, y, w, value, label, color = C.accent1) {
  slide.addText(value, T({ x, y, w, h: 0.95, fontSize: 48, bold: true, color, fontFace: THEME.headFontFace, objectName: name("stat") }));
  slide.addText(label, T({ x, y: y + 1.0, w, h: 0.7, fontSize: 14, color: C.text2, objectName: name("stat-label") }));
}

function box(slide, x, y, w, h, text, { fill = C.background2, color = C.text1, size = 13, bold = false, line } = {}) {
  slide.addShape(pres.shapes.ROUNDED_RECTANGLE, { x, y, w, h, rectRadius: 0.06, fill: { color: fill }, line: { color: line || fill, width: 1.25 }, objectName: name("box") });
  slide.addText(text, T({ x: x + 0.1, y, w: w - 0.2, h, fontSize: size, bold, color, align: "center", valign: "middle", objectName: name("box-text") }));
}

function arrow(slide, x1, y1, x2, y2, color = HEX.accent5) {
  slide.addShape(pres.shapes.LINE, {
    x: Math.min(x1, x2), y: Math.min(y1, y2), w: Math.abs(x2 - x1) || 0.001, h: Math.abs(y2 - y1) || 0.001,
    flipH: x2 < x1, flipV: y2 < y1, line: { color, width: 1.75, endArrowType: "triangle" }, objectName: name("arrow"),
  });
}

function bullets(items, size = 15) {
  return items.map((t, i) => ({ text: t, options: { bullet: true, breakLine: i < items.length - 1, paraSpaceAfter: 6, fontSize: size } }));
}

const header = { fill: { color: C.text2 }, color: C.background1, bold: true, fontSize: 13 };
const cell = (t, o = {}) => ({ text: t, options: Object.assign({ fontSize: 13, color: C.text1 }, o) });

// ================================================================= 1. Title
pres.addSection({ title: "Introduction" });
let s = pres.addSlide({ masterName: "DARK_TITLE", sectionTitle: "Introduction" });
s.addText("Tasky on AWS: built insecure on purpose, then caught", { placeholder: "title" });
s.addText("Technical Exercise v4 · Raja · EKS + MongoDB VM, Terraform, GitHub Actions, AWS-native security controls", { placeholder: "body" });
s.addShape(pres.shapes.OVAL, { x: W - M - 0.5, y: 1.2, w: 0.5, h: 0.5, fill: { color: C.accent1 }, line: { color: C.accent1 }, objectName: "motif-teal" });
s.addShape(pres.shapes.OVAL, { x: W - M - 1.1, y: 1.2, w: 0.5, h: 0.5, fill: { color: C.accent2 }, line: { color: C.accent2 }, objectName: "motif-red" });
s.addNotes("~1 min. Introduce myself. Thesis: I built a two-tier app with six required weaknesses, automated everything, and then proved which controls stop or detect each weakness, including where they don't. Mix of slides and live demo; please interrupt with questions.");

// ================================================================= 2. Scope
s = pres.addSlide({ masterName: "CONTENT", sectionTitle: "Introduction" });
s.addText("What was asked, and where it stands", { placeholder: "title" });
const reqs = [
  ["Web app on Kubernetes", "Rebuilt image with wizexercise.txt, private EKS, Ingress + ALB, cluster-admin app", C.accent1],
  ["MongoDB VM", "Outdated Ubuntu + MongoDB, public SSH, over-permissive role, auth on, K8s-only access", C.accent2],
  ["Backups", "Daily automated dump to object storage that is publicly readable and listable", C.accent2],
  ["Dev(Sec)Ops", "Code in VCS, IaC pipeline, app pipeline, repo controls, IaC + image scanning", C.accent4],
  ["Cloud-native security", "Control-plane audit logging, preventative and detective controls, demonstrated", C.accent1],
  ["Presentation", "Approach, challenges, weaknesses and consequences, value of the tooling", C.accent5],
];
reqs.forEach(([h, b, a], i) => {
  const col = i % 3, row = Math.floor(i / 3);
  card(s, M + col * 4.1, 1.5 + row * 2.2, 3.85, 1.95, { head: h, body: b, accent: a });
});
s.addText([{ text: "0 failing", options: { bold: true, color: C.accent1, fontSize: 28 } }, { text: "   every mandatory requirement implemented and checked live (docs/wiz-technical-exercise-final-assessment.md)", options: { color: C.text2, fontSize: 15 } }], T({ x: M, y: 5.95, w: W - 2 * M, h: 0.6, valign: "middle" }));
s.addNotes("~1 min. Six areas. Every mandatory requirement is implemented and was re-checked live in a full audit (docs/wiz-technical-exercise-final-assessment.md). Be upfront about what the audit flagged and how it was closed: the nightly backup run, and an alarm our own log delivery kept red. Red dots are where the exercise required weaknesses; teal is controls; violet is pipelines. HTTPS on lab.todo.college is a bonus, shown at the end.");

// ================================================================= 3. Architecture
pres.addSection({ title: "Build" });
s = pres.addSlide({ masterName: "CONTENT", sectionTitle: "Build" });
s.addText("Architecture: two tiers, one VPC", { placeholder: "title" });
// VPC frame
s.addShape(pres.shapes.ROUNDED_RECTANGLE, { x: 2.35, y: 1.45, w: 7.1, h: 4.95, rectRadius: 0.06, fill: { color: C.background1 }, line: { color: HEX.accent5, width: 1, dashType: "dash" }, objectName: "vpc" });
s.addText("VPC 10.0.0.0/16 · 2 AZs · us-east-1", T({ x: 2.55, y: 1.55, w: 5, h: 0.3, fontSize: 11, color: C.accent5 }));
s.addShape(pres.shapes.ROUNDED_RECTANGLE, { x: 2.6, y: 1.95, w: 6.6, h: 1.85, rectRadius: 0.05, fill: { color: "FDECE8" }, line: { color: "FDECE8" }, objectName: "public-subnets" });
s.addText("Public subnets", T({ x: 2.8, y: 2.02, w: 3, h: 0.3, fontSize: 11, bold: true, color: C.accent2 }));
s.addShape(pres.shapes.ROUNDED_RECTANGLE, { x: 2.6, y: 4.05, w: 6.6, h: 2.15, rectRadius: 0.05, fill: { color: "E4F4F2" }, line: { color: "E4F4F2" }, objectName: "private-subnets" });
s.addText("Private subnets", T({ x: 2.8, y: 4.12, w: 3, h: 0.3, fontSize: 11, bold: true, color: C.accent1 }));
box(s, 0.45, 2.55, 1.5, 0.75, "Internet", { fill: C.text2, color: C.background1, bold: true });
box(s, 2.85, 2.45, 1.9, 0.95, "ALB\n(Ingress)", { fill: C.background1, line: HEX.accent5, bold: true });
box(s, 5.55, 2.4, 3.4, 1.05, "MongoDB VM\nUbuntu 20.04 · Mongo 4.4.29\nSSH 0.0.0.0/0 · ec2:* role", { fill: C.background1, line: HEX.accent2, size: 12 });
box(s, 2.85, 4.65, 2.6, 1.2, "EKS 1.36 nodes ×2\ntasky pods ×2\n(cluster-admin SA)", { fill: C.background1, line: HEX.accent1, size: 12 });
box(s, 5.95, 4.65, 3.0, 1.2, "NAT GW · S3 endpoint\nLB Controller (Pod Identity)", { fill: C.background1, line: HEX.accent5, size: 12 });
box(s, 10.0, 2.4, 2.75, 1.05, "S3 backups\npublic read + list", { fill: C.background1, line: HEX.accent2, size: 12, bold: true });
arrow(s, 1.95, 2.92, 2.85, 2.92);
arrow(s, 3.8, 3.4, 3.8, 4.65);
arrow(s, 5.45, 5.0, 6.4, 3.45, HEX.accent1);
s.addText("27017 only from the EKS SG", T({ x: 6.35, y: 3.88, w: 2.6, h: 0.3, fontSize: 11, color: C.accent1, bold: true }));
arrow(s, 8.95, 2.92, 10.0, 2.92, HEX.accent2);
s.addText("daily dump", T({ x: 9.1, y: 3.05, w: 0.85, h: 0.3, fontSize: 11, color: C.accent2, align: "center" }));
// security services rail
const svc = ["CloudTrail + data events", "EKS audit logs", "AWS Config (10 rules)", "GuardDuty", "Inspector", "Security Hub FSBP", "KMS · Secrets Manager · ECR"];
s.addText("Around it", T({ x: 10.0, y: 3.75, w: 2.75, h: 0.35, fontSize: 13, bold: true, color: C.text1 }));
s.addText(bullets(svc, 12), T({ x: 10.0, y: 4.1, w: 2.75, h: 2.4, color: C.text2 }));
s.addNotes("~3 min. Walk the request path: Internet → ALB (created by the LB controller from the Ingress, IP targets) → pods in private subnets → MongoDB VM private IP (10.0.0.252 in the current deployment). SG on 27017 references the EKS cluster SG only. Backups: systemd timer → S3. Point out red = required weaknesses. LIVE: VPC subnets + route tables.");

// ================================================================= 4. By the numbers
s = pres.addSlide({ masterName: "CONTENT", sectionTitle: "Build" });
s.addText("By the numbers", { placeholder: "title" });
const stats = [
  ["120", "AWS resources from Terraform, applied by the pipeline after approval", C.accent4],
  ["92 → 0", "HIGH/CRITICAL image CVEs (upstream 2 CRIT / 90 HIGH vs rebuilt)", C.accent1],
  ["6", "required weaknesses (W1–W6), each tagged INTENTIONAL in code", C.accent2],
  ["7", "AWS Config rules NON_COMPLIANT, each naming the weak resource", C.accent1],
  ["4 / 4", "token-abuse API calls captured in the EKS audit log", C.accent1],
  ["12", "real issues hit and fixed, all in troubleshooting.md", C.accent3],
];
stats.forEach(([v, l, c], i) => {
  const col = i % 3, row = Math.floor(i / 3);
  stat(s, M + col * 4.1, 1.55 + row * 2.6, 3.7, v, l, c);
});
s.addNotes("~1 min. Anchor numbers; each is backed by raw output in security/evidence/aws-validation-2026-11-28.txt.");

// ================================================================= 5. Terraform
s = pres.addSlide({ masterName: "CONTENT", sectionTitle: "Build" });
s.addText("Terraform: own modules, no long-lived keys", { placeholder: "title" });
card(s, M, 1.5, 5.6, 2.45, { head: "Two stacks", body: bullets(["bootstrap (once): S3 state bucket, GitHub OIDC provider, 3 pipeline roles", "environments/dev: 6 own modules, network · eks · mongodb-vm · backup-bucket · ecr · security", "S3 backend with native lockfile locking (no DynamoDB)"], 14), accent: C.accent4 });
card(s, M, 4.15, 5.6, 2.45, { head: "Secrets never in git or user-data", body: bullets(["random_password → Secrets Manager (KMS CMK)", "VM reads its secret at boot; pipeline syncs the app secret into a K8s Secret", "EKS envelope-encrypts Secrets with KMS"], 14), accent: C.accent1 });
s.addTable([
  [cell("Pipeline role", header), cell("Trusted for", header), cell("Can do", header)],
  [cell("gha-infra-plan"), cell("PRs + main"), cell("ReadOnly + state")],
  [cell("gha-infra-apply"), cell("env infra-production (reviewer)"), cell("Admin")],
  [cell("gha-app-deploy"), cell("env app-production (main only)"), cell("1 ECR repo, 1 cluster, 1 secret")],
], { x: 6.6, y: 1.5, w: 6.1, colW: [1.75, 2.3, 2.05], rowH: 0.5, border: { type: "solid", color: HEX.lt2, pt: 1 }, fill: { color: C.background1 }, valign: "middle", objectName: "roles-table" });
s.addText("OIDC subject uses GitHub's immutable format repo:owner@<id>/repo@<id>, so a renamed or recreated repo can't assume the roles.", T({ x: 6.6, y: 4.15, w: 6.1, h: 0.9, fontSize: 14, italic: true, color: C.text2 }));
s.addNotes("~3 min. Why own modules: I can explain every line; no community-module churn. Bootstrap is local-state by design. Show the plan in CI (read-only role) and the approval gate. Story: the first CI plan failed because GitHub's immutable OIDC subject embeds numeric IDs; fixing it made the trust stronger. LIVE: GitHub Actions infra run with the approval.");

// ================================================================= 6. App & container
s = pres.addSlide({ masterName: "CONTENT", sectionTitle: "Build" });
s.addText("App and image: fix what ships", { placeholder: "title" });
s.addTable([
  [cell("", header), cell("Upstream Tasky", header), cell("Rebuilt image", header)],
  [cell("Base images", { bold: true }), cell("golang:1.19 → alpine:3.17.0 (EOL)"), cell("golang:1.27 → alpine:3.24")],
  [cell("Trivy HIGH/CRIT", { bold: true }), cell("90 / 2", { color: C.accent2, bold: true }), cell("0 / 0", { color: C.accent1, bold: true })],
  [cell("govulncheck", { bold: true }), cell("14 reachable", { color: C.accent2, bold: true }), cell("0", { color: C.accent1, bold: true })],
  [cell("Runs as", { bold: true }), cell("root"), cell("UID 10001, read-only root FS")],
  [cell("Mongo password", { bold: true }), cell("printed to pod logs", { color: C.accent2 }), cell("redacted (xxxxx)")],
  [cell("Empty SECRET_KEY", { bold: true }), cell("forgeable JWTs", { color: C.accent2 }), cell("refuses to start")],
], { x: M, y: 1.5, w: 6.7, colW: [1.9, 2.4, 2.4], rowH: 0.6, border: { type: "solid", color: HEX.lt2, pt: 1 }, valign: "middle", objectName: "before-after" });
s.addShape(pres.shapes.ROUNDED_RECTANGLE, { x: 7.6, y: 1.5, w: 5.13, h: 3.3, rectRadius: 0.08, fill: { color: C.text1 }, line: { color: C.text1 }, objectName: "terminal" });
s.addText([
  { text: "$ kubectl -n tasky exec deploy/tasky \\", options: { color: "7FD8CF", breakLine: true } },
  { text: "    -- cat /app/wizexercise.txt", options: { color: "7FD8CF", breakLine: true } },
  { text: "Name: Raja", options: { color: "FFFFFF", bold: true, breakLine: true } },
  { text: "Exercise: Wiz Technical Exercise v4", options: { color: "C9CED6", breakLine: true } },
  { text: "Application: Tasky (Go + MongoDB) on Amazon EKS", options: { color: "C9CED6", breakLine: true } },
  { text: "Git commit: ba9f918…", options: { color: "C9CED6", breakLine: true } },
  { text: "Image build date (UTC): 2026-11-28T10:42:06Z", options: { color: "C9CED6" } },
], T({ x: 7.85, y: 1.75, w: 4.7, h: 2.6, fontSize: 12, fontFace: "Courier New" }));
s.addText("Written by a Dockerfile RUN step, so it lives in an image layer. Checked in CI, in the deploy job, and live.", T({ x: 7.85, y: 3.8, w: 4.7, h: 0.8, fontSize: 14, color: "C9CED6" }));
s.addNotes("~3 min. Minimal changes, functionality unchanged (application/tasky/CHANGES.md). Two real upstream security bugs fixed: credential leak in logs, empty-key JWT forgery. Deliberately NOT fixed: the IDOR and cookie flags (A1/A2), documented. LIVE: kubectl exec cat /app/wizexercise.txt.");

// ================================================================= 7. Kubernetes
s = pres.addSlide({ masterName: "CONTENT", sectionTitle: "Build" });
s.addText("Kubernetes: private, with an over-privileged app", { placeholder: "title" });
card(s, M, 1.5, 3.9, 2.35, { head: "Private by default", body: bullets(["Nodes in 10.0.10.0/23 + 10.0.12.0/23, no external IP", "IMDSv2 hop limit 1: pods can't steal node creds", "Access entries, no aws-auth ConfigMap"], 13), accent: C.accent1 });
card(s, 4.72, 1.5, 3.9, 2.35, { head: "Exposed the right way", body: bullets(["Ingress class alb → internet-facing ALB", "target-type ip, 2 replicas, probes", "MONGODB_URI env from Secret tasky-secrets"], 13), accent: C.accent4 });
card(s, 8.84, 1.5, 3.9, 2.35, { head: "W6: cluster-admin app", body: bullets(["SA tasky bound to ClusterRole cluster-admin", "Token auto-mounted in every pod", "PSA baseline still rejects privileged pods"], 13), accent: C.accent2 });
s.addShape(pres.shapes.ROUNDED_RECTANGLE, { x: M, y: 4.1, w: W - 2 * M, h: 2.15, rectRadius: 0.08, fill: { color: C.text1 }, line: { color: C.text1 }, objectName: "terminal-k8s" });
s.addText([
  { text: "$ kubectl auth can-i '*' '*' --as=system:serviceaccount:tasky:tasky", options: { color: "7FD8CF", breakLine: true } },
  { text: "yes", options: { color: "FF8A73", bold: true, breakLine: true } },
  { text: "$ kubectl -n tasky run priv-test --image=busybox --overrides='{…\"privileged\":true…}'", options: { color: "7FD8CF", breakLine: true } },
  { text: "Error from server (Forbidden): violates PodSecurity \"baseline:latest\": privileged", options: { color: "FFFFFF", breakLine: true } },
  { text: "$ kubectl -n tasky get ingress tasky   →   k8s-tasky-tasky-…us-east-1.elb.amazonaws.com", options: { color: "C9CED6" } },
], T({ x: M + 0.3, y: 4.3, w: W - 2 * M - 0.6, h: 1.8, fontSize: 14, fontFace: "Courier New" }));
s.addNotes("~4 min. LIVE: get nodes -o wide (no external IPs), get ns --show-labels (PSA), pods/svc/ingress, env wiring, logs (password redacted), auth can-i, PSA rejection. Explain why IMDS hop limit 1 forced me to pass region/vpcId to the LB controller.");

// ================================================================= 8. MongoDB & backups
s = pres.addSlide({ masterName: "CONTENT", sectionTitle: "Build" });
s.addText("MongoDB VM and daily backups", { placeholder: "title" });
s.addTable([
  [cell("Check (live)", header), cell("Result", header)],
  [cell("OS / SSH / DB"), cell("Ubuntu 20.04.6 · OpenSSH 8.2p1 · MongoDB v4.4.29 (held)")],
  [cell("Unauthenticated query"), cell("rejected: requires authentication", { color: C.accent1, bold: true })],
  [cell("27017 from the internet"), cell("BLOCKED (timeout)", { color: C.accent1, bold: true })],
  [cell("27017 from an EKS pod"), cell("OPEN", { color: C.accent1, bold: true })],
  [cell("22 from the internet"), cell("OPEN [W3]", { color: C.accent2, bold: true })],
  [cell("Backup schedule"), cell("systemd timer, next run 02:04 UTC; first runs in S3")],
  [cell("Anonymous list + GET"), cell("HTTP 200: dump contains emails + bcrypt hashes [W5]", { color: C.accent2, bold: true })],
], { x: M, y: 1.5, w: 7.6, colW: [2.6, 5.0], rowH: 0.55, border: { type: "solid", color: HEX.lt2, pt: 1 }, valign: "middle", objectName: "mongo-table" });
card(s, 8.6, 1.5, 4.13, 4.45, { head: "How it's built", body: bullets(["user-data writes config only; passwords come from Secrets Manager at boot", "3 users: admin · tasky (readWrite go-mongodb) · backup", "mongo-backup.sh: secret fetched at run time, mongodump --archive --gzip → s3://…/backups/", "Tested offline on Ubuntu 20.04 with stubbed aws/systemctl"], 13), accent: C.accent1 });
s.addNotes("~4 min. LIVE: add a todo in the browser, SSH to the VM, query MongoDB with admin creds from Secrets Manager, list-timers, then anonymous curl of the bucket listing. Story: the first real boot failed because Ubuntu's own apt held the dpkg lock, which the container test couldn't reproduce. Fixed with DPkg::Lock::Timeout.");

// ================================================================= 9. Pipelines
pres.addSection({ title: "DevSecOps" });
s = pres.addSlide({ masterName: "CONTENT", sectionTitle: "DevSecOps" });
s.addText("Pipelines: gates before anything reaches AWS", { placeholder: "title" });
const flow = (y, label, steps, color) => {
  s.addText(label, T({ x: M, y: y + 0.18, w: 1.4, h: 0.6, fontSize: 14, bold: true, color }));
  const bw = 1.72, gap = 0.21;
  steps.forEach((st, i) => {
    const x = 2.1 + i * (bw + gap);
    box(s, x, y, bw, 0.95, st, { fill: C.background1, line: i === steps.length - 1 ? HEX.accent2 : HEX.lt2, size: 12 });
    if (i < steps.length - 1) arrow(s, x + bw, y + 0.47, x + bw + gap, y + 0.47);
  });
};
flow(1.55, "infra", ["fmt · validate shellcheck", "Checkov (gate) + Trivy config", "plan (OIDC read-only)", "approval infra-production", "apply + LB controller"], HEX.accent4);
flow(2.95, "app", ["vet · test -race govulncheck", "build + check wizexercise", "Trivy image (gate) + SBOM", "Checkov K8s (gate)", "push scanned bytes → deploy → verify"], HEX.accent4);
flow(4.35, "repo", ["gitleaks history", "CodeQL security-extended", "secret scanning push protection", "Dependabot", "branch protection 1 review + 5 checks"], HEX.accent4);
s.addText("All actions pinned to commit SHAs, scanners pinned by image digest, default GITHUB_TOKEN read-only, intentional findings skipped inline with a reason (no soft_fail).", T({ x: M, y: 5.7, w: W - 2 * M, h: 0.7, fontSize: 14, italic: true, color: C.text2 }));
s.addNotes("~5 min. LIVE: Actions runs + Security tab (Checkov/Trivy/CodeQL SARIF) + branch protection. Stories: (1) CI caught toolchain drift: go.mod said 1.26.0 → 38 stdlib vulns; the image uses 1.27; pinned. (2) Checkov missed SSH 0.0.0.0/0; Trivy caught it: why two scanners. (3) The deploy pushes the exact scanned image (artifact), never a rebuild.");

// ================================================================= 10. Weaknesses
pres.addSection({ title: "Security" });
s = pres.addSlide({ masterName: "CONTENT", sectionTitle: "Security" });
s.addText("Six required weaknesses, and what caught them", { placeholder: "title" });
const R = (t) => cell(t, { color: C.accent2, bold: true });
s.addTable([
  [cell("ID", header), cell("Weakness", header), cell("Why it matters", header), cell("Detected by (verified)", header)],
  [R("W1"), cell("Ubuntu 20.04, old kernel/OpenSSH"), cell("No patches; local privesc after SSH"), cell("Inspector: 306 CRIT / 1,778 HIGH")],
  [R("W2"), cell("MongoDB 4.4.29 (EOL), held"), cell("Known server CVEs, no fixes"), cell("Gap: Inspector 0 (3rd-party repo)", { color: C.accent3, bold: true })],
  [R("W3"), cell("SSH 0.0.0.0/0"), cell("Global brute-force surface"), cell("Config restricted-ssh · Sec Hub EC2.18 · Trivy")],
  [R("W4"), cell("VM role ec2:* + iam:PassRole *"), cell("VM compromise → account compute"), cell("Config full-access rule · CloudTrail · alarms")],
  [R("W5"), cell("Backups public read + list"), cell("Data breach with zero exploit"), cell("GuardDuty 8.0 · Sec Hub S3.2 · data events")],
  [R("W6"), cell("App SA = cluster-admin"), cell("Web RCE → cluster takeover"), cell("EKS audit log (4/4 calls) · Checkov")],
], { x: M, y: 1.5, w: W - 2 * M, colW: [0.7, 3.4, 3.6, 4.43], rowH: 0.7, border: { type: "solid", color: HEX.lt2, pt: 1 }, valign: "middle", objectName: "weakness-table" });
s.addNotes("~3 min. Be explicit that these are required by the exercise and tagged INTENTIONAL in code. Call out the honest gap: Inspector doesn't see MongoDB from MongoDB's own apt repo. Full detail in security/security-findings.md.");

// ================================================================= 11. Attack paths
s = pres.addSlide({ masterName: "CONTENT", sectionTitle: "Security" });
s.addText("Attack paths: separate findings, one story", { placeholder: "title" });
const path3 = (y, label, steps, color) => {
  s.addText(label, T({ x: M, y: y + 0.12, w: 2.0, h: 0.75, fontSize: 13, bold: true, color }));
  const bw = 2.3, gap = 0.27;
  steps.forEach((st, i) => {
    const x = 2.7 + i * (bw + gap);
    box(s, x, y, bw, 0.9, st, { fill: i === steps.length - 1 ? "FDECE8" : C.background2, size: 12, bold: i === steps.length - 1 });
    if (i < steps.length - 1) arrow(s, x + bw, y + 0.45, x + bw + gap, y + 0.45, HEX.accent2);
  });
};
path3(1.55, "1 · No exploit", ["Anonymous S3 list [W5]", "GET latest dump", "mongorestore locally", "emails + bcrypt hashes"], HEX.accent2);
path3(2.85, "2 · Web app", ["RCE / dependency in Tasky", "read SA token [W6]", "get secret tasky-secrets", "DB creds + JWT key"], HEX.accent2);
path3(4.15, "3 · SSH", ["SSH :22 [W3] on EOL OS [W1]", "IMDSv2 → role creds [W4]", "run-instances, snapshots, PassRole", "account compute + data"], HEX.accent2);
s.addText("Toxic combination: an internet-exposed VM with EOL software and an admin-like role, holding data that is also in a public bucket. Native tools report each piece separately; connecting them into one prioritised path is what a graph-based CNAPP adds.", T({ x: M, y: 5.35, w: W - 2 * M, h: 1.1, fontSize: 15, italic: true, color: C.text1 }));
s.addNotes("~4 min. LIVE: anonymous curl of the bucket; the token-abuse commands from the pod (list kube-system secrets, decode MONGODB_URI). No Wiz tenant was provided, so I describe the value and don't claim Wiz findings.");

// ================================================================= 12. Preventative
s = pres.addSlide({ masterName: "CONTENT", sectionTitle: "Security" });
s.addText("Preventative controls, tested as an attacker", { placeholder: "title" });
const ok = (t) => cell(t, { color: C.accent1, bold: true });
s.addTable([
  [cell("Attempt (from the VM, instance-role creds)", header), cell("Result", header)],
  [cell("run-instances t3.micro, IMDSv2 (W4 capability)"), cell("allowed (DryRunOperation)")],
  [cell("run-instances c5.4xlarge (crypto-mining)"), ok("explicit deny in permissions boundary")],
  [cell("run-instances without IMDSv2"), ok("explicit deny in permissions boundary")],
  [cell("any EC2 call in eu-west-1"), ok("explicit deny in permissions boundary")],
  [cell("iam create-user backdoor-admin"), ok("explicit deny in permissions boundary")],
  [cell("cloudtrail stop-logging"), cell("denied: no identity permission; boundary is the backstop", { color: C.accent3, bold: true })],
], { x: M, y: 1.5, w: 7.9, colW: [4.2, 3.7], rowH: 0.56, border: { type: "solid", color: HEX.lt2, pt: 1 }, valign: "middle", objectName: "boundary-table" });
card(s, 8.9, 1.5, 3.83, 3.95, { head: "Also preventative", body: bullets(["PSA baseline: privileged pod rejected", "S3 TLS-only: plain HTTP → 403", "EBS encryption by default: true", "ECR tags IMMUTABLE + scan on push", "CI gates block unscanned code"], 13), accent: C.accent1 });
s.addNotes("~3 min. The boundary keeps the required 'can create VMs' but caps the blast radius. Effective = identity ∩ boundary. Be precise about stop-logging: it was denied because the role never had the permission; the boundary is the backstop. LIVE: run two of these on the VM.");

// ================================================================= 13. Detective
s = pres.addSlide({ masterName: "CONTENT", sectionTitle: "Security" });
s.addText("Detective controls: what AWS caught on its own", { placeholder: "title" });
const det = [
  ["AWS Config", "7 rules NON_COMPLIANT with resource IDs: bucket ×2, SSH SG, ec2:* policy, public IP, public EKS endpoint", C.accent1],
  ["GuardDuty", "Policy:S3/BucketAnonymousAccessGranted, severity 8.0, on the backup bucket", C.accent1],
  ["CloudTrail", "Boundary denials by the instance role; ANONYMOUS ListObjects/GetObject with source IP (data events)", C.accent1],
  ["EKS audit log", "SA tasky: list secrets (kube-system), clusterrolebindings, nodes; get tasky-secrets, all 200", C.accent1],
  ["Alarms", "AuditTamperAttempts + UnauthorizedAPICalls went to ALARM", C.accent1],
  ["Gaps", "Inspector misses MongoDB (3rd-party repo) and EKS nodes (no SSM); GuardDuty silent on token abuse", C.accent3],
];
det.forEach(([h, b, a], i) => {
  const col = i % 2, row = Math.floor(i / 2);
  card(s, M + col * 6.13, 1.45 + row * 1.75, 5.93, 1.6, { head: h, body: b, accent: a, bodySize: 13 });
});
s.addNotes("~3 min. LIVE: Config rules page, GuardDuty finding, Logs Insights query on the EKS audit log, CloudTrail data event. Audit logging requirement = CloudTrail multi-region with log validation + KMS, plus EKS api/audit/authenticator logs.");

// ================================================================= 14. Challenges
pres.addSection({ title: "Wrap-up" });
s = pres.addSlide({ masterName: "CONTENT", sectionTitle: "Wrap-up" });
s.addText("Challenges: what broke, and the lesson", { placeholder: "title" });
const ch = [
  ["First boot ≠ container test", "Ubuntu's apt held the dpkg lock; MongoDB never installed. Fix: DPkg::Lock::Timeout."],
  ["Immutable OIDC subject", "GitHub embeds owner/repo IDs in sub; name-based trust failed. Fix: ID-based trust (stronger)."],
  ["CI toolchain drift", "go.mod pulled Go 1.26.0 into CI (38 vulns) vs 1.27 in the image. Fix: pin one version."],
  ["An alarm we kept red ourselves", "Log delivery hit KMS AccessDenied every 5 min, so UnauthorizedAPICalls never cleared. Fix: narrow key-policy grant."],
  ["Scanner blind spots", "Checkov missed open SSH; Trivy caught it. Run two engines, gate on one."],
  ["Upstream app bugs", "Password in logs, forgeable JWTs, context leaks: found by vet/tests, fixed minimally."],
];
ch.forEach(([h, b], i) => {
  const col = i % 3, row = Math.floor(i / 3);
  card(s, M + col * 4.1, 1.5 + row * 2.45, 3.85, 2.2, { head: h, body: b, accent: C.accent3, headSize: 15 });
});
s.addNotes("~3 min. Pick 2-3 depending on time. Theme: each failure was caught by a control or a test, and each fix is in docs/troubleshooting.md with the diagnosis.");

// ================================================================= 15. Recommendations
s = pres.addSlide({ masterName: "CONTENT", sectionTitle: "Wrap-up" });
s.addText("If this were production: fix order", { placeholder: "title" });
const fix = [
  ["1", "Make backups private", "BPA on, SSE-KMS, pre-signed URLs, Object Lock"],
  ["2", "Remove cluster-admin", "Delete the binding; automountServiceAccountToken: false"],
  ["3", "Close SSH", "SSM Session Manager (already installed and permitted)"],
  ["4", "Least-privilege VM role", "Only GetSecretValue + PutObject; keep the boundary"],
  ["5", "Upgrade OS + DB", "Ubuntu 24.04 + MongoDB 8 (or Atlas/DocumentDB), private subnet"],
  ["6", "Guardrails at scale", "SCPs, Config auto-remediation, Kyverno, NetworkPolicy, WAF + HSTS (HTTPS done)"],
];
fix.forEach(([n, h, b], i) => {
  const y = 1.45 + i * 0.86;
  s.addShape(pres.shapes.OVAL, { x: M, y, w: 0.6, h: 0.6, fill: { color: i < 2 ? C.accent2 : C.accent1 }, line: { color: i < 2 ? C.accent2 : C.accent1 }, objectName: name("num") });
  s.addText(n, T({ x: M, y, w: 0.6, h: 0.6, fontSize: 18, bold: true, color: C.background1, align: "center", valign: "middle" }));
  s.addText(h, T({ x: M + 0.85, y: y + 0.08, w: 3.6, h: 0.45, fontSize: 17, bold: true, color: C.text1 }));
  s.addText(b, T({ x: 4.9, y: y + 0.1, w: 7.8, h: 0.45, fontSize: 15, color: C.text2 }));
});
s.addNotes("~2 min. Ordered by risk reduced per hour of effort (security/remediation.md). Close with where a CNAPP helps: correlating these into attack paths and prioritising #1 and #2 automatically.");

// ================================================================= 16. Bonus: HTTPS
s = pres.addSlide({ masterName: "CONTENT", sectionTitle: "Wrap-up" });
s.addText("Bonus: HTTPS on lab.todo.college (fixes E2)", { placeholder: "title" });
const tlsFlow = [
  ["Browser", C.background2, C.text1],
  ["GoDaddy\n4 NS records \"lab\"", C.background2, C.text1],
  ["Route 53 zone\nalias A → ALB", C.background2, C.text1],
  ["ALB :443\nACM cert, TLS 1.2/1.3\n:80 → 301", C.accent1, C.background1],
  ["Tasky pods :8080\nprivate subnets", C.background2, C.text1],
];
const tfw = 2.05, tgap = 0.47;
tlsFlow.forEach(([t, fill, color], i) => {
  const x = M + i * (tfw + tgap);
  box(s, x, 1.5, tfw, 1.15, t, { fill, color, size: 13, bold: i === 3 });
  if (i < tlsFlow.length - 1) arrow(s, x + tfw + 0.05, 2.075, x + tfw + tgap - 0.05, 2.075);
});
card(s, M, 3.0, 3.85, 2.45, { head: "Fail-safe by design", body: "TLS turns on only when preflight sees the delegation in public DNS. Without a domain the same pipeline deploys HTTP-only, exactly as the brief describes.", accent: C.accent1 });
card(s, M + 4.1, 3.0, 3.85, 2.45, { head: "What changed", body: "Route 53 zone (bootstrap), ACM certificate (tls.tf), ingress-tls.yaml, alias record written by the deploy job. W1–W6 untouched.", accent: C.accent4 });
card(s, M + 8.2, 3.0, 3.85, 2.45, { head: "Verified 2026-12-01", body: "HTTP → 301 → HTTPS · HTTPS 200 · CN=lab.todo.college, issuer Amazon · TLS 1.3/1.2, 1.1 refused · end-to-end OK", accent: C.accent6 });
s.addText("Not done: HSTS, WAF, DNSSEC · TLS ends at the ALB (HTTP inside the VPC) · cookies still lack Secure (A2)",
  T({ x: M, y: 5.75, w: W - 2 * M, h: 0.5, fontSize: 14, color: C.accent3, valign: "middle" }));
s.addNotes("~2 min. Present as 'how I fixed E2', after the required walkthrough. LIVE: curl -sI http://lab.todo.college (301), the certificate in the browser, then diff kubernetes/ingress.yaml kubernetes/ingress-tls.yaml. Story: the first real run left TLS off because my preflight's zone lookup filter returned nothing; the HTTP fallback kept the app up, and the fix was one line. Evidence: security/evidence/tls-validation-2026-12-01.txt.");

// ================================================================= 17. Close
s = pres.addSlide({ masterName: "DARK_TITLE", sectionTitle: "Wrap-up" });
s.addText("Live demo and questions", { placeholder: "title" });
s.addText("github.com/raja-test96/technical-exercise · demo-guide.md · evidence in security/evidence/", { placeholder: "body" });
s.addShape(pres.shapes.OVAL, { x: W - M - 0.5, y: 1.2, w: 0.5, h: 0.5, fill: { color: C.accent1 }, line: { color: C.accent1 }, objectName: "motif-teal-end" });
s.addShape(pres.shapes.OVAL, { x: W - M - 1.1, y: 1.2, w: 0.5, h: 0.5, fill: { color: C.accent2 }, line: { color: C.accent2 }, objectName: "motif-red-end" });
s.addNotes("Remaining time: questions. Remember to tear down after the interview (scripts/teardown.sh or the infra destroy workflow). Costs about $8/day while running.");

(async () => {
  await pres.writeFile({ fileName: OUT });
  await applyTheme(OUT, THEME);
  console.log("wrote", OUT);
})();

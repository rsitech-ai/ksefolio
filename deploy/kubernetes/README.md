# Kubernetes sketch (not HA, not production)

Minimal manifest sketch for running the KSeFolio **API** and **worker** on a
cluster. This is an honest layout for operators who already know Kubernetes —
**not** a production-ready or high-availability profile.

> Prefer **[Community Docker Compose](../compose/)** (`deploy/compose/`) for
> contributor and self-host preview. Compose is the supported community path.

## What this is / is not

| Claim | Status |
| --- | --- |
| Deployment + Service for `api` and `worker` | **Sketch present** |
| ConfigMap / Secret **placeholders** | **Present** (fill locally; never commit real secrets) |
| Postgres | **External preferred**, or optional **non-prod** StatefulSet stub |
| NetworkPolicy | **Sketch present** (default-deny ingress + API :8080 from anywhere; no egress lock-down) |
| HPA (API, CPU) | **Sketch present** (`hpa-api.yaml`; needs metrics-server; min=1 max=3) |
| PDB (API) | **Sketch present** (`pdb-api.yaml`; `minAvailable: 1`) |
| Worker HPA / worker PDB | **Omitted** (leased/stateful jobs; not autoscaled here) |
| Worker podAntiAffinity | **Sketch only** (commented soft PreferNoSchedule / hostname in `deployment-worker.yaml`; no-op at `replicas=1`) |
| API TopologySpreadConstraints | **Sketch only** (commented soft ScheduleAnyway / hostname in `deployment-api.yaml`; no-op at `replicas=1`) |
| True HA (multi-AZ, zone topology spread, multi-replica baseline, Helm) | **Not started** — hostname spread / anti-affinity sketches ≠ HA |
| Migration Job / Helm chart / production hardening | **Not started** |
| Production-ready deploy | **No — do not claim this** |

`ponytail:` single replica by default; HPA/PDB/NetworkPolicy are **sketches only**
(metrics-server + policy CNI required where noted) — ceiling: **not** multi-AZ HA
and not release-gated; upgrade path: Plan 05 hardened Helm/systemd profiles when
evidence lands.

## Prerequisites

1. Build the server image from the repo root:

   ```bash
   docker build -f server/Dockerfile -t ksefolio-server:local .
   ```

2. Load or push that image where your cluster can pull it (kind/minikube load,
   private registry, etc.). Edit `image:` in the Deployments if the tag differs.

3. Provide PostgreSQL and S3-compatible object storage **outside** this sketch,
   or apply the non-prod Postgres stub (local experiments only).

4. For the API HPA sketch: a working **metrics-server** (or other
   `metrics.k8s.io` provider). Without it, the HPA object applies but does not
   scale.

## Apply (sketch only)

```bash
cd deploy/kubernetes

# 1. Fill placeholders (do not commit filled secrets).
#    secret.yaml uses <set-via-sealed-secret> placeholders — edit a local copy or use sealed-secrets / external secrets.
kubectl apply -f configmap.yaml
kubectl apply -f secret.yaml

# 2. Prefer an external managed Postgres. Optional non-prod stub only:
# kubectl apply -f postgres-statefulset.stub.yaml

# 3. API + worker
kubectl apply -f deployment-api.yaml
kubectl apply -f service-api.yaml
kubectl apply -f deployment-worker.yaml

# 4. NetworkPolicy sketch (after workloads; CNI-dependent — no-op without policy CNI)
kubectl apply -f networkpolicy.yaml

# 5. Optional API HPA + PDB sketches (not HA; HPA needs metrics-server)
kubectl apply -f hpa-api.yaml
kubectl apply -f pdb-api.yaml
```

API Service defaults to `ClusterIP` on port `8080`. Port-forward for a quick
check:

```bash
kubectl port-forward svc/ksefolio-api 8080:8080
curl -fsS http://127.0.0.1:8080/health/live
```

## Environment

Non-secret knobs live in `configmap.yaml`. Secrets (`KSEFOLIO_DATABASE_URL`,
S3 keys, OIDC client secret) live in `secret.yaml` placeholders only.

The binary reads **`KSEFOLIO_DATABASE_URL` only**. For a dedicated worker
BYPASSRLS login, fill `KSEFOLIO_WORKER_DATABASE_URL` in the Secret and point the
worker Deployment `secretKeyRef` at that key (commented alternative in
`deployment-worker.yaml`). Otherwise share the API URL and `SET LOCAL ROLE`
(same pattern as Compose).

See [`deploy/compose/.env.example`](../compose/.env.example) and
[community-compose.md](../../docs/operations/community-compose.md) for variable
meanings.

## Postgres

**Preferred:** point `KSEFOLIO_DATABASE_URL` / `KSEFOLIO_WORKER_DATABASE_URL` at
an **external** Postgres (managed service or operator-managed cluster DB).

**Stub:** `postgres-statefulset.stub.yaml` is a **non-production** single-node
StatefulSet for local cluster experiments. It is **not** HA, **not** backed up,
and **not** suitable for any financial data.

## NetworkPolicy (sketch)

`networkpolicy.yaml` is a **minimal** ingress sketch:

1. Default-deny ingress for pods labeled `app.kubernetes.io/part-of: ksefolio`
2. Allow `ksefolio-api` TCP **8080** from anywhere (not an ingress-controller allowlist)

**Ceilings:** enforcement requires a policy-capable CNI (cluster-dependent); egress is
**unrestricted** (worker/api need Postgres, DNS, HTTPS — lock-down deferred). This is
**not** production-hardened and **not** an HA claim.

Apply **after** Deployments/Services (see apply order above). Applying only the
default-deny policy without the API allow rule blocks API probes/traffic.

## HPA / PDB (sketches only)

| Manifest | What it does | What it does **not** |
| --- | --- | --- |
| `hpa-api.yaml` | CPU target ~70%, `minReplicas=1`, `maxReplicas=3` on `ksefolio-api` | Multi-AZ HA, custom metrics, worker scaling |
| `pdb-api.yaml` | `minAvailable: 1` for `ksefolio-api` | Redundancy when `replicas=1`; zone failure tolerance |

**Worker:** no HPA (job leases / stateful work) and no worker PDB in this sketch.
Commented soft `podAntiAffinity` (PreferNoSchedule, `kubernetes.io/hostname`) lives
in `deployment-worker.yaml` for operators who raise `replicas` later — **disabled**
by default; at `replicas=1` it would be a no-op even if uncommented.

**API TopologySpreadConstraints:** commented soft `ScheduleAnyway` / `kubernetes.io/hostname`
sketch lives in `deployment-api.yaml` — **disabled** by default; at `replicas=1` it would
be a no-op even if uncommented. Hostname soft spread ≠ zone / multi-AZ HA.

`ponytail:` HPA needs metrics-server; PDB on a 1-replica Deployment only limits
voluntary disruption; worker anti-affinity + API topology-spread sketches are soft
hostname preference only — ceiling: **not** multi-AZ HA; upgrade: multi-replica
baseline + `topology.kubernetes.io/zone` (+ DoNotSchedule) + Plan 05 Helm HA profile
(+ worker lease-collision review before scaling workers).

## Honesty checklist

- [ ] Image built and pullable
- [ ] Secrets filled out-of-band (not in git)
- [ ] External Postgres (or conscious use of non-prod stub)
- [ ] Object store (S3/MinIO) reachable from pods
- [ ] metrics-server present **if** applying `hpa-api.yaml`
- [ ] You are **not** treating HPA/PDB sketches as production or multi-AZ HA

Matrix row: **Partial** — K8s sketch **Done** (NetworkPolicy + HPA/PDB sketches
**Partial**; worker anti-affinity + API TopologySpread sketches **Partial**/commented);
**true HA still open**. See
[spec-coverage-matrix.md](../../docs/architecture/spec-coverage-matrix.md).

# OpenCode Agent Server

Start with one OpenCode server at `https://opencode.internal.drmoo.io`.
Start investigations manually from the browser or CLI. Both clients should
reach the same sessions so you can disconnect, reconnect, interrupt a task,
and correct the agent without starting over.

Use a single GitOps-managed `SandboxClaim` from day one. Future agents can
request the same environment by creating another claim. No custom CLI,
scheduler, or multi-server dashboard needed for the first deployment.

## Architecture

```text
Browser or OpenCode CLI
  → internal DNS → Envoy (HTTPS) → HTTPRoute → primary Service
  → OpenCode server → LiteLLM → local model

Flux manages:
  SandboxClaim/opencode-primary
    → SandboxWarmPool/opencode
      → SandboxTemplate/opencode

Agent Sandbox controller provisions:
  Sandbox → Pod running OpenCode
```

Keep the controller and workloads in the `agents` namespace. CRDs and
required cluster-level RBAC remain cluster-scoped. Use two Flux
Kustomizations under `kubernetes/homelab/apps/agents/`:

- `agent-sandbox/`: pinned controller, core CRD, and extensions.
- `opencode/`: template, pool, primary claim, configuration, network
  policies, Service, and HTTPRoute. Depend on controller and CRD readiness.

Use `agents.x-k8s.io/v1beta1` for `Sandbox` and
`extensions.agents.x-k8s.io/v1beta1` for the template, pool, and claim.
Check manifests against the pinned release's [API reference](https://agent-sandbox.sigs.k8s.io/docs/api/).

## Implementation Stages

**Stop after each stage.** Validate locally, summarize changes and remaining
checks, then wait for the owner to review, commit, and push. After Flux
reconciles, verify the deployment with read-only checks before continuing.
Keep all cluster changes in Git, including test workloads and encrypted
Secrets.

### 1. Install Agent Sandbox

- Register the `agents` namespace and both app directories as they are added.
- Install the controller and extensions through Flux. Verify namespace
  overrides, service account bindings, and support for the v1beta1 APIs.
- Confirm the controller is healthy and all four CRDs are established.

### 2. Establish Isolation

- Verify gVisor support for the deployed Talos version and test `runsc`
  with the OpenCode image before enabling agent execution. If unsupported,
  stop and review alternatives before using a weaker isolation boundary.
  PID namespaces isolate process visibility; ordinary containers still
  share the node kernel.
- Use separate controller and sandbox service accounts. Disable token
  automount for the sandbox, run as non-root, drop capabilities, and set
  resource limits. Restrict who can edit templates, mount credentials,
  or assign the primary routing label.
- Apply Cilium policies to sandbox Pods. Allow only required DNS, LiteLLM
  egress, and ingress from the internal gateway. Verify the sandbox cannot
  reach the Kubernetes API, controller, unrelated services, or internet.

### 3. Provision One OpenCode Server

- Define `SandboxTemplate/opencode` with a pinned OpenCode V2 image, the
  verified runtime, development tools, and read-only configuration mounts.
  Manage `AGENTS.md` and `opencode.json` in Git through ConfigMaps.
- For the single trusted prototype, External Secrets mounts the existing
  LiteLLM master key from Bitwarden. OpenCode lists only the two local Qwen
  aliases, but anyone with shell access can use the key directly for paid
  models and administrative requests. Replace it with scoped access before
  allowing untrusted tasks or additional users. External Secrets generates a
  separate OpenCode server password once. Both credentials are shared by
  claims from this template.
- Define `SandboxWarmPool/opencode` with `sandboxTemplateRef.name: opencode`
  and `replicas: 0`. Verify cold provisioning with the pinned controller.
  Zero refers to spare environments; the primary claim stays active.
- Define `SandboxClaim/opencode-primary` with `warmPoolRef.name: opencode`.
  Use claim-specific `additionalPodMetadata.labels` to assign
  `sandbox.users.io/instance: opencode-primary`. Keep this label off the
  shared template so future claims cannot receive primary traffic by default.
- Each sandbox gets a 10 GiB `ceph-block` PVC for `/home/opencode`, including
  `workspace/` and `.local/share/opencode/`. The controller retains the PVC
  after sandbox deletion. A new sandbox may require manual data recovery
  from the old PVC. Verify restart recovery before relying on persistence.
  Leave expiration unset for this Flux-managed claim. Flux would recreate
  an expired claim still present in Git.

Confirm one sandbox becomes ready, loads the instructions, and answers a
test prompt through local inference. Sessions on this server share a
filesystem and security boundary. Use separate claims for isolated work.

### 4. Enable Browser and CLI Access

- Create a stable ClusterIP Service selecting only the primary claim's Pod.
  Route `opencode.internal.drmoo.io` through the `https` listener on
  `networking/envoy-internal`. Configure internal DNS and support long-lived
  streaming connections.
- Add certificate coverage for this hostname. The existing `*.drmoo.io`
  certificate does not cover `opencode.internal.drmoo.io`.
- Verify [OpenCode V2 authentication](https://opencode.ai/docs/) and pairing
  for both clients before exposing the route. Require authentication even
  on the LAN. Keep the sandbox management API private.
- Start a session in the browser, then connect from the
  [OpenCode CLI](https://opencode.ai/docs/cli):

  ```sh
  opencode --server https://opencode.internal.drmoo.io
  ```

Confirm the CLI can open the same conversation, steer or interrupt the
agent, and reconnect after disconnecting. Verify unauthenticated requests
fail and the endpoint is unreachable from the public internet.

## Future Work

1. Supply a sanitized repository checkout and scoped, read-only Flux
   evidence. Start with failed Kustomizations and HelmReleases.
2. Validate proposed patches independently. Keep GitHub write credentials
   in a separate publisher and require human review of draft PRs.
3. Use the [Agent Sandbox Go SDK](https://agent-sandbox.sigs.k8s.io/docs/go-client/)
   to request disposable claims from the same pool. Let the workflow own
   temporary claims and cleanup. Keep the primary claim under Flux.
4. Add a daily Argo CronWorkflow once manual investigations prove useful.
   Keep additional agents private until per-agent access is designed.

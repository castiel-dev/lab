Team Members:

- Ferhat Mohamed Tahar: https://github.com/ferhatmedtahar
- Naoum Ahmed: https://github.com/ahmedsweng
- Omar Chabira: https://github.com/omar-opt

---

# Part A

## Exercise 1

(a) On the image `ghcr.io/castiel-dev/lab:99158b0…`:

- **126 packages** in the SBOM (125 components + the image itself).
- **25 Python**, **87 Debian**, **13 binary** components.
- **7 declared** dependencies in `requirements.txt`.

(b) The 7 declared packages are only the direct Python dependencies. The SBOM also lists:

- the **transitive Python** packages that pip installed (`starlette`, `pydantic`, `anyio`, `urllib3`, …), plus `pip` and the application itself;
- all the **operating-system** packages of `python:3.12-slim` (87 Debian packages: libc, openssl, zlib, …), which nobody declares in `requirements.txt`;
- a few binaries found by syft.

So the gap is dependency resolution + the base image, not a scanner error.

(c) Only the **Python group**. `pip-audit -r requirements.txt` resolves the Python tree, so it can see the 7 direct packages and their transitive Python dependencies. It never opens the Debian layer, so the 87 OS packages are invisible to it.

---

# Part B

## Exercise 2

(a) Trivy in lab sheet 3: **2 HIGH, 0 CRITICAL** (both in `zlib1g`). Grype on this image: **31 HIGH, 0 CRITICAL**, plus 42 medium, 9 low and 2 negligible (`--only-fixed`, 84 findings). The 31 highs are all in `openssl` / `libssl3t64` / `openssl-provider-legacy` (27) and `libc6` / `libc-bin` (4).

(b) The two scanners do not use the same data. Each has its own vulnerability database and its own matching rules (Debian tracker vs NVD/GHSA, CPE vs purl, different severity source). Here Grype blames OpenSSL 3.5.9 and libc, while Trivy blamed `zlib1g`. The image builds are also from different dates, so the base layers are not identical.

(c) The new advisory only says "this version is vulnerable". With `sbom.spdx.json` you can re-scan the stored list offline and answer at once: **did the image we shipped contain that package at that version?** You do not need the image (the tag may be gone) and you do not rebuild. That is the evidence for "were we exposed?", and it tells you which deployments to fix.

---

# Part C

## Exercise 3

The `image` job now has `id-token: write` and `attestations: write`, and runs `actions/attest@v4` right after the build-push step, with the image name and digest as subject and `push-to-registry: true`.

(a) A successful `gh attestation verify` proves that this digest was built by:

- the repository **castiel-dev/lab** and its workflow file `.github/workflows/ci.yaml`;
- a specific **commit** and branch/event on GitHub Actions;
- a GitHub-hosted **builder** (the workflow identity from the OIDC token), at a given time;
- and that the signed statement still matches the image digest in the registry.

(b) It does **not** prove that the image is safe. Provenance says who built it and from what; it says nothing about the vulnerabilities or the quality of the content.

(c) There is no long-lived key because of **`id-token: write`**. During the run, GitHub gives the job a short-lived OIDC token that says "this is workflow X in repo Y at commit Z". Sigstore exchanges it for a short-lived signing certificate, signs the attestation, and publishes it (registry + transparency log). The private key lives for minutes inside the run and is thrown away; verifiers trust the GitHub identity, not a stored secret.

Note: the verification output is produced by the `main` run of the merged workflow. The image that exists now (`99158b0`) predates the step, so `gh attestation verify` returns HTTP 404 for it. After the merge, run:

```bash
gh attestation verify "oci://$IMG" -R castiel-dev/lab; echo "exit=$?"
gh attestation verify oci://docker.io/library/nginx:latest -R castiel-dev/lab; echo "exit=$?"
```

The first must exit 0 (provenance found and matching), the second must exit 1 (nginx was not built by our repo).

---

# Part D

## Exercise 4

The image is pinned as `ghcr.io/castiel-dev/lab@sha256:130f896f7867c0400d1b0ccd48d45b6ad925c65351f0fbe2a67d966de3efb80f`.

(a) A digest is the hash of the manifest, so it names **one exact image**. Whoever owns the registry account can re-push a tag and change what `:<sha>` or `:latest` points to; a node that pulls later gets different content under the same name. A digest cannot be repointed: different content has a different hash, and the runtime checks it. So the digest removes the registry owner's power to change silently what the name means.

(b) Keep the human-readable tag next to the hash, as a comment (done in `k8s/deployment.yaml`): `# built from main 99158b0 (tag 99158b0bc2472b...)`. Image labels such as `org.opencontainers.image.revision` and `version` do the same job in the registry.

Deployment check: `docker inspect --format '{{index .RepoDigests 0}}'` gave the digest above, the Deployment rolled out 3/3, and `curl localhost:8080/version` answered `{"version":"1.0.0","commit":"99158b0bc2472bb8dfd4193d7f7fb2ba18254284",...}`. The digest and the `BUILD_SHA` agree, so it is the same build.

The Argo CD refresh (`kubectl -n argocd annotate application scoreboard …`) applies the change once the pinned manifest is committed and pushed on the `deploy` branch, which is the branch Argo CD follows.

---

# Part E

## Exercise 5

(a) The four DORA numbers of the team:

- **Deployment frequency: 4 deployments on 2026-12-06**, all in about 2 hours. Command: `git log origin/deploy --grep='^deploy:' --format='%ad' --date=short | sort | uniq -c` → `4 2026-12-06`. Assumption: one `deploy:` commit is one production deployment.
- **Lead time for changes: about 3 minutes.** The canary commit `0a338bc` is at 01:28:25 and Argo CD applies it on its next sync (3 minutes by default). Assumption: the commit is the start of the change and Argo's reconciliation is the moment it reaches production. Changes that go through `main` cannot be timed this way: the `deploy` branch is updated by hand.
- **Change failure rate: 25 %.** One revert (`Revert "deploy: inject 20% errors on /scoreboard"`, `3610d9f`) out of 4 `deploy:` commits. Command: `git log origin/deploy --format='%ad %s' --date=iso | grep -E 'deploy:|Revert '`. Assumption: a revert is a failed deployment and there were no other incidents.
- **Time to restore: 4 min 32 s.** Bad deploy `de56dd2` at 01:07:23 → revert `3610d9f` at 01:11:55. Add Argo's sync and the rollout (about 3 min) and the service is healthy again in roughly 8 minutes. Assumption: the failure starts at the bad deploy and ends when the revert lands.

The pipeline itself is healthy: `gh run list --workflow=ci.yaml --branch=main --limit 50 --json conclusion --jq '.[].conclusion' | sort | uniq -c` → `9 success`.

(b) **Time to restore** is the one we cannot measure honestly. Git records the revert commit, not when the incident was detected and not when the service was actually healthy again. We only have author timestamps, and they are guesses. To measure it we should record the alert/incident start and end (Alertmanager/Grafana timestamps, Argo CD sync and health history, or the first green `/readyz` after the fix). Lead time is also only an estimate for the same reason: the deploy branch is not fed by CI.

(c) Two ways to deploy more often and make the software worse:

1. Push directly to the `deploy` branch and skip review (what we did in this lab). Deployments get faster and more frequent, and unreviewed changes reach production.
2. Remove or relax the CI gates (tests, lint, `pip-audit`, secret scan), or deploy even when they fail. Frequency goes up, and broken or vulnerable code ships more often.

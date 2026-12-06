Team Members:

- Ferhat Mohamed Tahar: https://github.com/ferhatmedtahar
- Naoum Ahmed: https://github.com/ahmedsweng
- Omar Chabira: https://github.com/omar-opt

---

# Part A

## Exercise 1

(a) The connection goes from the cluster to GitHub. Argo CD runs inside the cluster, and its repo-server opens an outgoing HTTPS connection to GitHub to pull the `deploy` branch. GitHub never connects to the cluster, so the cluster needs no public address.

(b)

- GitHub Actions running `kubectl apply`: the job needs the cluster credentials (a kubeconfig, a token or a certificate), stored as a GitHub secret. It also needs to reach the cluster API server, so the API server must have an address that is reachable from the internet.
- Argo CD: it needs only read access to the repository. Here the repository is public, so it needs no password at all. The cluster credentials stay inside the cluster (a service account), and nothing outside has them.

(c) The Argo CD (pull) method is the smaller target. There is no open inbound port on the cluster, and no cluster credential is stored outside it. If an attacker steals the secret of the Actions method, they control the cluster directly. With Argo CD, the attacker must first push a change to `deploy`, and that branch is the one that goes through review.

---

# Part B

## Exercise 2

(a) One replica. The command first sets 5, but after a few seconds the Deployment is back to `1/1` and the four extra pods are `Terminating`.

(b) `selfHeal: true` in the `syncPolicy.automated` block of `cluster/argocd-app.yaml`. Argo CD compares the live cluster with Git all the time. When they differ (here `replicas: 5` against `replicas: 1`), it applies Git again.

(c) The manual repair does not last. Argo CD cancels it within seconds, so the engineer cannot fix production with `kubectl edit`, `scale` or `set env`. The cluster only keeps what is in Git.

(d) The engineer must make the fix as a commit in Git: change the manifest on the `deploy` branch (or `git revert` the bad commit) and push it. Argo CD then applies the change, and the fix stays in the history with an author and a date.

---

# Part C

## Exercise 3

(a) The budget is 0.5 % of 30 days. 30 days = 30 × 24 × 60 = 43 200 minutes, and 0.005 × 43 200 = **216 minutes** (3.6 hours) of total failure.

(b) My measure: 200 requests gave `ok=161 err=39`, so the error ratio is 39 / 200 = **0.195**. It is very close to the 0.2 that we set with `ERROR_RATE`. The small gap comes from chance, because each request fails at random with probability 0.2. The metric agrees: `status="2xx"` is 161 and `status="5xx"` is 39 for `route="/scoreboard"`.

(c) The budget is 0.005 of the requests. With 0.195 of the requests failing, the budget is used 0.195 / 0.005 = 39 times faster than the allowed rate. The month is 720 hours, so the budget is gone after 720 / 39 ≈ **18.5 hours** (3.6 h / 0.195 gives the same result), if the traffic stays the same.

(d) The metric is `scoreboard_http_requests_total`, with the labels `route` and `status`. Alert when the ratio of 5xx requests is above the 0.5 % that the objective allows:

```promql
sum(rate(scoreboard_http_requests_total{route="/scoreboard", status="5xx"}[5m]))
  /
sum(rate(scoreboard_http_requests_total{route="/scoreboard"}[5m]))
  > 0.005
```

In practice, we would alert on a burn rate: for example `> 14.4 * 0.005` on both a 5-minute and a 1-hour window, which would use 2 % of the monthly budget in one hour. This avoids pages for a short spike.

## Exercise 4

(a)

- `git revert` leaves a new commit in Git: `Revert "deploy: inject 20% errors on /scoreboard"`. It has an author, a date and a message, it is public, reviewable, and it stays next to the commit that caused the problem. Argo CD also keeps this in its sync history.
- `kubectl rollout undo` leaves only a new revision of the Deployment inside the cluster (`kubectl rollout history` shows numbers with `CHANGE-CAUSE <none>`). There is no author, no reason, and nothing in Git. The record is lost if the namespace is deleted or the cluster is rebuilt.

(b) The cluster follows the `deploy` branch, not `main`. With `selfHeal: true`, Argo CD detects that the live Deployment differs from `deploy` and applies `deploy` again within seconds. So the `kubectl apply -f k8s/` from `main` is cancelled. (If `main` and `deploy` have identical manifests, as they do after the revert, nothing changes.) The same rule explains why `rollout undo` is the weaker tool: Git would still say `ERROR_RATE: 0.2`, so Argo CD would put the bad version back. Only a commit on `deploy` changes the desired state.

---

# Part D

## Exercise 5

(a) In my run of 20 requests: 16 answers `decay` and 4 answers `static`. That is close to the expected 3 to 1 (15 and 5). The count changes a little on each run.

(b) The Service selects on `app: scoreboard` only, and both Deployments put this label on their pods. So the Service has four endpoints (three stable pods and one canary pod) and `kube-proxy` chooses one of them at random for each connection. The canary is 1 pod out of 4, so it gets about 25 % of the traffic. The ratio is decided by the number of pods that carry the label, not by a setting for percentages.

(c) Keep one canary pod and set `replicas: 9` in `k8s/deployment.yaml`. Then the canary is 1 pod out of 10, which is about 10 % of the traffic. (The Service cannot split traffic by percentage on its own. For exact percentages, we would need a tool like Argo Rollouts, or an ingress or a service mesh.)

(d) Argo CD has `prune: true` and `selfHeal: true`: the desired state is what Git says. If I ran `kubectl delete` on the canary, Git would still contain `deployment-canary.yaml`, so Argo CD would create the canary again within seconds. Removing the file with `git rm` changes the desired state, and Argo CD prunes the canary. It also leaves a commit (`deploy: reject the canary`) with the author and the reason.

(e) The metric is `scoreboard_http_requests_total` (and a latency histogram, if there is one), compared between the canary pods and the stable pods. Rule: compute the error ratio `5xx / all requests` for the canary and for the stable version. If the canary ratio is higher than the stable one (for example more than twice, or above the 0.5 % of the objective) during a few minutes, and it has at least a minimum number of requests, the program stops the rollout and removes the canary. If the ratio stays good for the whole analysis period, it increases the traffic step by step (10 %, 25 %, 50 %, 100 %). Argo Rollouts and Flagger work this way.

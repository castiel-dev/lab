Team Members:

- Ferhat Mohamed Tahar: https://github.com/ferhatmedtahar
- Naoum Ahmed: https://github.com/ahmedsweng
- Omar Chabira: https://github.com/omar-opt

---

# Part A

`kind create cluster --name scoreboard` stopped with `node(s) already exist for a cluster with the name "scoreboard"`. The cluster from the earlier attempt was still up. `kubectl get nodes` showed one node, `scoreboard-control-plane`, STATUS `Ready`, version v1.37.0. `kubectl get pods -A` showed every system pod `1/1 Running`.

`cluster/kind.yaml` asks for a single control-plane node and maps container port 30080 to port 8080 on the laptop. That is how `localhost:8080` reaches the NodePort later.

## Exercise 1

kind runs the control plane and the only worker on the same node. The kubelet does not appear in `kubectl get pods`. It runs inside the node container. The pods we saw fall into three groups.

Control plane:

- `kube-apiserver` is the API. `kubectl` talks only to it, and it is the component that writes to etcd.
- `etcd` stores every object in the cluster.
- `kube-scheduler` chooses a node for each new pod.
- `kube-controller-manager` runs the controllers that keep replicas, endpoints and the other objects in line with what we asked for.

On the node:

- `kube-proxy` installs the rules that send Service traffic to the pods behind it.
- `kindnet` is the kind network plugin. It gives each pod an IP and routes between them.

Addons, in `kube-system` and `local-path-storage`, but not part of the control plane:

- `coredns`, two pods, answers cluster DNS names such as `scoreboard.scoreboard.svc.cluster.local`.
- `local-path-provisioner` creates a folder on the node when a PersistentVolumeClaim asks for the `local-path` storage class. We did not use it. The scoreboard stores SQLite on an `emptyDir`.

---

# Part B

The Deployment was applied once with `image: ghcr.io/OWNER/REPO:SHA`. Kubernetes rejected that name before any pull: the pod `scoreboard-75d78fcc7b-n68kp` stayed `0/1 InvalidImageName`, and `./tools/smoke.sh localhost:8080` failed on liveness. The capitals in `OWNER/REPO` make the name illegal. A missing tag would have been `ErrImagePull` instead.

We set the image to the one the pipeline published for the current `main` commit:

`ghcr.io/castiel-dev/lab:66450730f2d7ea2083cfad34571844304b1576f9`

The admin token is a Secret created in the cluster (`scoreboard-admin`, key `token`). The value is not in any file we commit. After `kubectl apply -f k8s/`, pod `scoreboard-86f46fbfdc-2gjvv` became `1/1 Running` at `10.244.0.6`. The Service endpoint was `10.244.0.6:8000`. The smoke test printed `all good`, and `/version` returned that same commit.

## Exercise 2

(a) We changed only the Service selector, from `app: scoreboard` to `app: scoreboard-v2`, and applied that file. `kubectl get endpoints scoreboard` then showed `<none>`. The pod was still `1/1 Running`. A Service does not look at pod names. It collects pods whose labels match the selector, and nothing is labelled `app: scoreboard-v2`. With an empty endpoint list the NodePort has nowhere to send a connection, so the smoke test failed on liveness.

(b) We put the selector back to `app: scoreboard` and applied again. The endpoint returned as `10.244.0.6:8000`. It was the same pod the whole time. Only the link from the Service to that pod had been removed and put back.

---

# Part C

## Exercise 3

(a) `kubectl set env` pointed `DATABASE_URL` at `sqlite:////nonexistent/x.db`. About 30 seconds later there were two pods:

| Pod | READY | STATUS | RESTARTS |
|---|---|---|---|
| `scoreboard-7f67c5f9b4-g4svv` (new) | 0/1 | Running | 0 |
| `scoreboard-86f46fbfdc-2gjvv` (old) | 1/1 | Running | 0 |

The new pod's log says `database not reachable` with `OSError: [Errno 30] Read-only file system: '/nonexistent'`. `/readyz` answers 503 and `/healthz` answers 200. Startup and liveness both call `/healthz`, so Kubernetes treats the process as alive and leaves it running. Readiness is what holds it at `0/1` and keeps it out of the Service. A restart would not create `/nonexistent`.

(b) The endpoint stayed `10.244.0.6:8000`, the old pod. With one replica the rolling update keeps the old pod until the new one is Ready. The new one never became Ready, so traffic never moved.

(c) The three probes in `k8s/deployment.yaml` ask three different questions:

- `startupProbe` reads `/healthz`: has it finished booting? It may fail for up to 30 tries, 2 seconds apart, and the other two probes wait.
- `livenessProbe` reads `/healthz`: is the process stuck? Three failures, 10 seconds apart, and the kubelet restarts the container.
- `readinessProbe` reads `/readyz`: should this pod receive traffic? Two failures, 5 seconds apart, and the pod leaves the Service. It is not restarted.

We then patched the liveness path to `/readyz`, so a database failure counted as a dead process. The new pod stayed `0/1 Running` and its restarts climbed: 0 at 40 seconds, 1 at about 60 seconds, 2 at about 80 seconds, 3 at about 2 minutes. That is one restart every 30–40 seconds, which is `failureThreshold: 3` times `periodSeconds: 10`. The old pod stayed `1/1` with 0 restarts, and the endpoint did not move. Each restart booted, passed `/healthz`, failed `/readyz`, and was killed again.

`kubectl apply -f k8s/` put the manifest back. The rollout finished on the original pod, with liveness on `/healthz` and the SQLite path under `/data`.

---

# Part D

## Exercise 4

(a) `kubectl set image` moved the container to `ghcr.io/castiel-dev/lab:does-not-exist`. Two pods were visible:

| Pod | READY | STATUS |
|---|---|---|
| `scoreboard-69694cc5db-b547g` (new) | 0/1 | ErrImagePull |
| `scoreboard-86f46fbfdc-2gjvv` (old) | 1/1 | Running |

The new pod cannot start, because that tag is not in the registry. The old pod is the previous ReplicaSet, still Ready.

(b) The smoke test still printed `all good`, and `/version` was still `66450730f2d7ea2083cfad34571844304b1576f9`. The bad pod never joined the Service, so every request kept hitting the old pod. A bad release did not take the scoreboard down.

(c) Before the undo, the live Deployment said `image: ghcr.io/castiel-dev/lab:does-not-exist`. `k8s/deployment.yaml` still said `image: ghcr.io/castiel-dev/lab:66450730f2d7ea2083cfad34571844304b1576f9`. `set image` changes the cluster and leaves the file alone. `kubectl rollout undo` restored the previous revision, and `rollout status` printed `successfully rolled out`. After that, the live image and the file were the same SHA again. The undo used the ReplicaSet history, not the file on disk.

---

# Part E

## Exercise 5

(a) `kubectl scale deploy/scoreboard --replicas=2` is a change that exists only in the cluster. `kubectl diff -f k8s/` showed it: the live object had `replicas: 2`, the file has `replicas: 1`. We kept the file as the copy we want to hand in and ran `kubectl apply -f k8s/`. The second pod went away. A second `kubectl diff -f k8s/` printed nothing, and the Deployment is back to 1 ready replica at `10.244.0.6:8000`.

`git log --oneline -5` is only earlier commits on `main`:

```
6645073 Revise TP3 answers for clarity and detail #10
0358950 Revise TP3 answers for clarity and detail
a6e722f Merge pull request #9 from castiel-dev/docs/clean-tp3
bc08dd0 docs: rewrite TP3 answers without terminal output
0f6f67f Merge pull request #8 from castiel-dev/answers/tp3
```

None of the four commands that changed the running cluster appear there: `kubectl set env`, `kubectl patch`, `kubectl set image` and `kubectl scale`. They are not commits. Git has no memory of the broken database, the liveness patch, the missing image or the extra replica. The cluster did, until we applied `k8s/` again. The files in `cluster/` and `k8s/` are the copy that can be reviewed, re-applied and rolled back.

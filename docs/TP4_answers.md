Team Members:

- Ferhat Mohamed Tahar: https://github.com/ferhatmedtahar
- Naoum Ahmed: https://github.com/ahmedsweng
- Omar Chabira: https://github.com/omar-opt

---

# Part A

## Exercise 1

- `kube-apiserver`: the cluster has no API, so nothing can read or change its objects.
- `etcd`: the cluster has nowhere to store those objects.
- `kube-scheduler`: a new pod is never assigned to a node, so it never starts.

---

# Part B

## Exercise 2

(a) A Service compares its selector with the labels on the pods. Every pod that matches is written into the EndpointSlice, and that is where the Service sends traffic.

(b) The selector is now `app: scoreboard-v2`, and the running pod is labelled `app: scoreboard`. Nothing matches, so the EndpointSlice has no addresses.

---

# Part C

## Exercise 3

(a) The new pod stayed Ready `0/1` with `0` restarts. The old pod stayed `1/1` Running and kept serving.

(b) After two minutes the new pod had `3` restarts.

(c) The startup probe and the liveness probe read `/healthz`. The readiness probe reads `/readyz`. After the bad `DATABASE_URL`, `/healthz` still returns 200 and `/readyz` returns 503, so the new pod is left running and is kept out of the Service. After the patch, liveness reads `/readyz` too, so the same 503 restarts the container about every 30 seconds.

(d) A restart does not create `/nonexistent`. The second configuration spends the pod on a restart loop, while the first one leaves the process up and simply stops sending it traffic.

---

# Part D

## Exercise 4

(a) The new pod was `0/1` `ErrImagePull`, so it never became Ready. The Deployment's rolling update keeps the previous pod until the new one is Ready, and the smoke test was still talking to that old pod.

(b) It records a new revision in the Deployment's rollout history. That history stays in the cluster.

(c) `k8s/deployment.yaml` still says `image: ghcr.io/castiel-dev/lab:66450730f2d7ea2083cfad34571844304b1576f9`. The file was not part of the undo.

---

# Part E

## Exercise 5

(a) None of them. `set env`, `patch`, `set image` and `scale` are not in the files. A colleague still sees the original database path, liveness on `/healthz`, the real image, and `replicas: 1`.

(b) Argo CD. It reads the files from Git and changes the cluster back when the two disagree.

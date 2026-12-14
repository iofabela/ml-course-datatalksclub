# Homework 10 — Kubernetes and Model Serving (ML Zoomcamp 2026)

This homework deploys the Homework 5 lead-scoring API to a local Kubernetes cluster created with [kind](https://kind.sigs.k8s.io/). It covers building and loading the image, deploying it, exposing it with a `ClusterIP` service and port forwarding, and configuring a HorizontalPodAutoscaler.

Homework instructions: [cohorts/2026/homework/10-kubernetes/homework.md](https://github.com/DataTalksClub/machine-learning-zoomcamp/blob/f5c2dce89d462d8086fc42798d51a042fb7f3c65/cohorts/2026/homework/10-kubernetes/homework.md)

## Answers

| # | Question | Answer |
|---|----------|--------|
| 1 | `conversion_probability` from the local container | **0.770** (raw value 0.769799) |
| 2 | `kind` / `kubectl` versions (not graded) | kind 0.33.0, kubectl v1.37.4 |
| 3 | Smallest deployable unit Kubernetes creates and manages | **Pod** |
| 4 | `TYPE` of the `kubernetes` service | **ClusterIP** |
| 5 | Command that loads a local image into kind | **`kind load docker-image`** |
| 6 | Container port in `deployment.yaml` | **9696** |
| 7 | Service selector that routes traffic to the deployment | **`app: subscription`** |
| 8 | `maxReplicas` in `hpa.yaml` | **3** |
| 9 | One practical idea from this module (reflection, 0 points) | see [Question 9](#question-9--reflection) |

Q2, Q9 and the live autoscaling results are **not graded**. Q2 and the autoscaling results are environment checks with no right or wrong answer: tool versions and replica counts depend on each machine. The graded questions are Q1 (number, ±0.005) and Q3–Q8 (multiple choice).

## Folder contents

This folder combines the course's `05-deployment` release (the API and model) with the `10-kubernetes` manifests, so every command runs from here. All files match the course release at commit `f5c2dce`, except `pyproject.toml` and `uv.lock`. Those have this project's name and slightly newer pydantic, idna and threadpoolctl; scikit-learn 1.7.2 and numpy 2.3.3 are unchanged.

| File | Purpose |
|------|---------|
| `pipeline.bin` | Course model artifact: `DictVectorizer` + `LogisticRegression`. SHA-256 `1646bbdc…29f1` |
| `model.py` | Feature lists and `normalize_record()`. Missing categories become `NA`; missing numbers become the training medians in `feature_defaults.json` |
| `predict.py` | FastAPI app: `GET /health` and `POST /predict`, port 9696 |
| `train.py` | Rebuilds the model from `data/course_lead_scoring_2026.csv` (optional) |
| `q6_test.py` | Sends the test lead to `/predict` and checks the response format. Optional argument: URL (default `http://localhost:9696/predict`) |
| `smoke_test.py` | Same prediction run directly, without the server |
| `Dockerfile` | `python:3.11.15-slim` image; installs dependencies with `uv sync --locked` |
| `deployment.yaml` | Deployment `subscription`: 1 replica, image `zoomcamp-model:2026-hw10`, port 9696, readiness probe on `/health` |
| `service.yaml` | Service `subscription`: `ClusterIP`, port 80 → 9696 |
| `hpa.yaml` | HPA `subscription-hpa`: 1–3 replicas, target 20% CPU |

## Prerequisites

- A Docker engine. This setup uses **Kiri**; Colima or Docker Desktop also work.
- `kubectl` and `kind` (`brew install kind`)
- `uv`, for the Python environment:

```bash
cd homeworks/10_lesson
uv sync --locked
```

All Python commands below use `uv run`, which always runs in this folder's `.venv`, so you don't need to activate it.

### Select the right Docker engine

The Docker CLI can talk to several engines, each set up as a **context**. kind and `docker build` both use the one currently selected:

```bash
docker context ls
```

```text
NAME            DOCKER ENDPOINT
colima *        ~/.colima/default/docker.sock   ← selected, but stopped
kiri            ~/.kiri/run/docker.sock         ← running
```

If the selected engine isn't running, `kind create cluster` fails with `failed to get docker info … docker.sock: no such file or directory`. Switch to the engine that is running:

```bash
docker context use kiri
docker info --format '{{.OperatingSystem}}'     # Kiri
```

Use the same engine for the whole homework: `kind load` copies images from whichever engine is selected.

## Question 1 — local container schema

```bash
docker build -t zoomcamp-model:2026-hw10 .
docker run --rm -d -p 9696:9696 --name hw10 zoomcamp-model:2026-hw10

curl -s localhost:9696/health     # model_sha256 should be 1646bbdc…29f1
uv run python q6_test.py
```

```python
{'conversion_probability': 0.769799, 'conversion': True}
```

**Answer: 0.770**

![Q1: container running in Kiri (left) and q6_test.py returning 0.769799 (right)](images/q1-local-container.png)

`/health` reports the model's SHA-256. Checking it confirms the container serves the course model, not an older image.

Stop the container before you continue, so port 9696 is free for port forwarding later:

```bash
docker stop hw10
```

## Question 2 — environment check

Run each command separately. A trailing `\` would join them into one line.

```bash
kind --version
kubectl version --client
```

```text
kind version 0.33.0
Client Version: v1.37.4
Kustomize Version: v5.8.1
```

![Q2: kind and kubectl versions](images/q2-versions.png)

Not graded: kind and kubectl are updated independently, so versions differ between students.

## Create the cluster

```bash
kind create cluster --name mlzoomcamp-2026
kubectl cluster-info --context kind-mlzoomcamp-2026
```

A named cluster (`kind-mlzoomcamp-2026` context) keeps the commands from accidentally targeting another local cluster.

## Question 3 — Kubernetes primitives

**Answer: Pod**

A Pod is the smallest unit Kubernetes deploys and manages. It wraps one or more containers that share the same network address and storage. Kubernetes never runs a bare container; it always runs a Pod.

- **Node:** a machine that Pods run on. Kubernetes doesn't create nodes; it schedules Pods onto them.
- **Deployment:** a higher-level object that creates and manages Pods (Q6).
- **Service:** a stable network address that routes traffic to Pods (Q7).

### Pod vs Node

| | Node | Pod |
|---|---|---|
| What it is | A machine (physical or virtual) | One or more containers running together |
| Role | Provides CPU, memory and network | Runs your application |
| Who creates it | You or your infrastructure (kind, a cloud provider) | Kubernetes, usually through a Deployment |
| How long it lives | Long-lived | Disposable: replaced when it crashes, scaled up or down |
| In this cluster | `mlzoomcamp-2026-control-plane` | `subscription-…`, after Q6 |

Think of a Node as a building and Pods as the rooms rented inside it. Kubernetes decides which Node each Pod goes on, based on free CPU and memory.

```bash
kubectl get nodes -o wide --context kind-mlzoomcamp-2026
```

```text
NAME                            STATUS   ROLES           VERSION   INTERNAL-IP   CONTAINER-RUNTIME
mlzoomcamp-2026-control-plane   Ready    control-plane   v1.37.0   172.18.0.2    containerd://2.3.4
```

With kind, the single Node is a Docker container running in Kiri. Every Pod in this homework, including all 3 HPA replicas, runs on it.

## Question 4 — default service type

```bash
kubectl get services --context kind-mlzoomcamp-2026
```

```text
NAME         TYPE        CLUSTER-IP   EXTERNAL-IP   PORT(S)   AGE
kubernetes   ClusterIP   10.96.0.1    <none>        443/TCP   87s
```

**Answer: ClusterIP**

![Q4: the kubernetes service is ClusterIP](images/q4-services.png)

`ClusterIP` is the default service type. It gets an address that is only reachable from inside the cluster, so `EXTERNAL-IP` is `<none>`. The built-in `kubernetes` service is how Pods reach the Kubernetes API. Our own service (Q7) also uses `ClusterIP`, which is why it's reached with `kubectl port-forward`.

## Question 5 — load the local image

```bash
kind load docker-image zoomcamp-model:2026-hw10 --name mlzoomcamp-2026
```

**Answer: `kind load docker-image`**

The kind Node is a container with its own image store, separate from the Docker engine's. The image built in Q1 exists only in Kiri, and this command copies it into the Node. `deployment.yaml` uses `imagePullPolicy: IfNotPresent`, so Kubernetes uses that copy instead of looking for the image on Docker Hub, where it doesn't exist.

- The tag must match the `image:` line in `deployment.yaml` exactly.
- `--name mlzoomcamp-2026` targets the named cluster. Without it, kind looks for a cluster called `kind`.
- After every rebuild, load the image again. kind doesn't pick up new builds on its own.

Check that the image is in the Node:

```bash
docker exec mlzoomcamp-2026-control-plane crictl images | grep zoomcamp
```

The other options do something else:

- `kind create cluster`: creates the cluster.
- `kind build node-image`: builds the image a kind Node itself runs from, not an app image.
- `kubectl apply`: sends manifests to the cluster. It doesn't move images.

## Question 6 — deploy the API

```bash
kubectl apply -f deployment.yaml --context kind-mlzoomcamp-2026
kubectl rollout status deployment/subscription --context kind-mlzoomcamp-2026
kubectl get pods --context kind-mlzoomcamp-2026
```

```text
NAME                            READY   STATUS    RESTARTS   AGE
subscription-7c9c5d48f4-vkm6c   1/1     Running   0          55s
```

**Answer: 9696**

![Q6: deployment applied, rolled out, Pod Running 1/1, and /health answering with the course model hash](images/q6-deployment.png)

From `deployment.yaml`:

```yaml
ports:
  - containerPort: 9696
readinessProbe:
  httpGet:
    path: /health
    port: 9696
```

The port is 9696 because the container starts uvicorn on it: the `Dockerfile` runs `--port 9696` and has `EXPOSE 9696`. `1/1` under READY means the readiness probe passed: `/health` answered, so Kubernetes sends traffic to this Pod.

### Verify the port

**1. Read it from the deployment:**

```bash
kubectl --context=kind-mlzoomcamp-2026 get deployment subscription \
  -o jsonpath='{.spec.template.spec.containers[0].ports}'
# [{"containerPort":9696,"protocol":"TCP"}]

kubectl --context=kind-mlzoomcamp-2026 describe pod -l app=subscription
#   Port:         9696/TCP
#   Readiness:    http-get http://:9696/health delay=2s timeout=1s period=5s
```

**2. Call the API from inside the Pod.** The image has no `curl`, so use Python:

```bash
kubectl --context=kind-mlzoomcamp-2026 exec deploy/subscription -- \
  python -c "import urllib.request;print(urllib.request.urlopen('http://localhost:9696/health').read().decode())"
```

**3. Use `curl` from the host, through a port-forward straight to the Pod.** In terminal 1:

```bash
kubectl --context=kind-mlzoomcamp-2026 port-forward deployment/subscription 9696:9696
```

In terminal 2:

```bash
curl -s localhost:9696/health
uv run python q6_test.py
```

```text
{"status":"ok","model_sha256":"1646bbdcd38d4f044da6b630c5b332c93a314245a8c21929011c42de51f629f1", ...}
{'conversion_probability': 0.769799, 'conversion': True}
```

This shows the Pod runs the course model and gives the same result as Q1.

In zsh, don't put `--context kind-mlzoomcamp-2026` in a variable: zsh doesn't split it into two words, and kubectl fails with `unknown flag`. Write `--context=kind-mlzoomcamp-2026` directly in the command.

## Question 7 — expose the deployment

```bash
kubectl apply -f service.yaml --context kind-mlzoomcamp-2026
kubectl get service subscription -o wide --context kind-mlzoomcamp-2026
```

**Answer: `app: subscription`**

A Service doesn't point at a Deployment by name. It sends traffic to every Pod whose labels match its `selector`. The label comes from the Pod template in `deployment.yaml`:

```yaml
# deployment.yaml                     # service.yaml
template:                             selector:
  metadata:                             app: subscription
    labels:                           ports:
      app: subscription                 - port: 80
                                          targetPort: 9696
```

The selector, the Pod's label and the endpoint the service sends traffic to:

```bash
kubectl --context=kind-mlzoomcamp-2026 get service subscription -o wide
kubectl --context=kind-mlzoomcamp-2026 get pods --show-labels
kubectl --context=kind-mlzoomcamp-2026 get endpointslices -l kubernetes.io/service-name=subscription
```

```text
SERVICE       TYPE        CLUSTER-IP      PORT(S)   SELECTOR
subscription  ClusterIP   10.96.165.150   80/TCP    app=subscription

POD                            LABELS
subscription-7c9c5d48f4-vkm6c  app=subscription,pod-template-hash=7c9c5d48f4

ENDPOINTS
10.244.0.5:9696     ← the Pod the service sends traffic to
```

Kubernetes keeps the matching Pods' addresses in an EndpointSlice. If the selector didn't match, for example `app: api`, `ENDPOINTS` would be empty and requests would fail even with the Pod running. When the HPA adds Pods, they get the same label and are added to the service automatically.

### Test through the service

The service listens on port 80 and forwards to the Pod's port 9696. In terminal 1:

```bash
kubectl port-forward service/subscription 9696:80 --context kind-mlzoomcamp-2026
```

In terminal 2:

```bash
uv run python q6_test.py
```

The probability should match Q1 (0.770 ± 0.005), and it does:

![Q7: service subscription (ClusterIP, 80/TCP), port-forward 9696:80, and q6_test.py through the service returning 0.769799](images/q7-service-port-forward.png)

## Question 8 — HPA configuration

```bash
kubectl apply -f hpa.yaml --context kind-mlzoomcamp-2026
kubectl get hpa subscription-hpa --context kind-mlzoomcamp-2026
```

```text
NAME               REFERENCE                 TARGETS              MINPODS   MAXPODS   REPLICAS
subscription-hpa   Deployment/subscription   cpu: <unknown>/20%   1         3         1
```

**Answer: 3**

From `hpa.yaml`:

```yaml
scaleTargetRef:
  kind: Deployment
  name: subscription
minReplicas: 1
maxReplicas: 3
metrics:
  - type: Resource
    resource:
      name: cpu
      target:
        type: Utilization
        averageUtilization: 20
```

The HPA keeps between 1 and 3 Pods of the `subscription` deployment. It adds Pods when their average CPU use goes above 20% of the CPU **request** (`100m` in `deployment.yaml`, so about 20m per Pod), and removes them when load drops. The question asks for the declared value because the number of replicas seen during a load test depends on the machine.

![Q8: HPA created with MINPODS 1, MAXPODS 3; CPU target unknown without metrics-server](images/q8-hpa.png)

`cpu: <unknown>/20%` means the cluster can't measure CPU yet: kind doesn't include metrics-server. The HPA is configured correctly but can't scale until metrics-server is installed. The section below explains this and shows a full scale-up and scale-down.

### More information: load test and metrics-server (optional)

<details>
<summary>Show the autoscaling experiment and the metrics-server explanation</summary>

#### Load test

Forward the service in terminal 1:

```bash
kubectl port-forward service/subscription 9696:80 --context kind-mlzoomcamp-2026
```

Watch the HPA in terminal 2:

```bash
kubectl get hpa subscription-hpa --watch --context kind-mlzoomcamp-2026
```

Send requests in a loop in terminal 3 (Ctrl+C to stop):

```bash
while true; do uv run python q6_test.py > /dev/null; done
```

The `uv run` loop starts a new Python process for each request, so it sends only a few requests per second. A faster option is `curl`:

```bash
while true; do
  curl -s -X POST localhost:9696/predict -H 'Content-Type: application/json' \
    -d '{"lead_source":"organic_search","industry":"technology","employment_status":"employed","location":"europe","number_of_courses_viewed":4,"annual_income":80304.0,"interaction_count":7,"lead_score":0.74}' > /dev/null
done
```

##### Result without metrics-server

A test of **75 seconds with 8 parallel workers (46,515 requests)** didn't add any replicas:

```text
t=0s    cpu: <unknown>/20%   1   3   1
t=25s   cpu: <unknown>/20%   1   3   1
t=50s   cpu: <unknown>/20%   1   3   1
t=75s   cpu: <unknown>/20%   1   3   1
```

`kubectl describe hpa subscription-hpa` explains why:

```text
ScalingActive  False  FailedGetResourceMetric  the HPA was unable to compute the replica count:
  failed to get cpu utilization: unable to fetch metrics from resource metrics API:
  the server could not find the requested resource (get pods.metrics.k8s.io)
```

kind doesn't include **metrics-server**, the component that measures Pod CPU and memory. Without it the HPA can't see CPU use, so it shows `<unknown>` and stays at its current replica count however heavy the load. The configuration is correct (`AbleToScale True`); only the metrics are missing.

#### metrics-server

##### What it is

metrics-server is a small add-on that collects **current CPU and memory usage** for every Pod and Node, and makes it available through the Kubernetes API:

```text
kubelet (on each Node)  ──►  metrics-server  ──►  Metrics API (metrics.k8s.io)
  measures containers        collects every ~15s       │
                             keeps only the latest     ├─► HPA: "is CPU above 20%?"
                             values in memory          └─► kubectl top pods / nodes
```

Kubernetes itself starts and restarts containers, but it doesn't measure their usage for other components to read. That job is left to metrics-server, which you install separately. Managed clusters such as EKS, GKE and AKS install it for you or offer it as a one-click add-on; kind leaves it out to stay minimal.

##### Why it matters

1. **Autoscaling.** The HPA works in a loop: read current CPU → compare with the target → change the replica count. Without metrics-server the first step fails and the HPA stops working (the result above).
2. **Seeing how much your Pods use.** `kubectl top pods` and `kubectl top nodes` return `error: Metrics API not available` without it.
3. **Choosing resource requests and limits.** The `cpu: 100m, memory: 64Mi` in `deployment.yaml` are guesses until you see real usage. `kubectl top` shows whether they're too high (wasted capacity) or too low (Pods slowed down or killed).

What it is **not**:

- **Not a monitoring system.** It stores only the latest values, with no history, graphs or alerts. For those, teams use Prometheus + Grafana, CloudWatch, Datadog and similar tools.
- **Not used for scheduling.** The scheduler places Pods based on their declared *requests*, not on measured usage, so Deployments, Services and Pods all work without it. That's why Q1–Q8 all worked.

| Situation | Needed? |
|---|---|
| Learning, deploying and exposing apps (Q1–Q8) | No |
| Seeing resource usage (`kubectl top`) | Yes |
| HPA on CPU or memory | **Yes, required** |
| Production clusters | Almost always installed, usually by the cloud provider |

##### Install it in kind

```bash
kubectl apply --context kind-mlzoomcamp-2026 \
  -f https://github.com/kubernetes-sigs/metrics-server/releases/latest/download/components.yaml
kubectl patch deployment metrics-server -n kube-system --context kind-mlzoomcamp-2026 \
  --type=json -p='[{"op":"add","path":"/spec/template/spec/containers/0/args/-","value":"--kubelet-insecure-tls"}]'
kubectl rollout status deployment/metrics-server -n kube-system --context kind-mlzoomcamp-2026
```

metrics-server reads usage from each Node's kubelet over HTTPS and checks the kubelet's certificate. kind Nodes use self-signed certificates that don't pass this check, so `--kubelet-insecure-tls` skips it. That's fine for a local test cluster; don't use it in production.

##### Usage with no load

After about a minute:

```bash
kubectl top nodes --context kind-mlzoomcamp-2026
kubectl top pods -A --context kind-mlzoomcamp-2026
```

```text
NAME                            CPU(cores)   CPU(%)   MEMORY(bytes)   MEMORY(%)
mlzoomcamp-2026-control-plane   262m         13%      1351Mi          16%

NAMESPACE            NAME                                          CPU(cores)   MEMORY(bytes)
default              subscription-7c9c5d48f4-vkm6c                 3m           94Mi
kube-system          coredns-559f6c778d-49csr                      2m           14Mi
kube-system          coredns-559f6c778d-kmt59                      2m           21Mi
kube-system          etcd-mlzoomcamp-2026-control-plane            21m          49Mi
kube-system          kindnet-lj69l                                 1m           40Mi
kube-system          kube-apiserver-mlzoomcamp-2026-control-plane  46m          243Mi
kube-system          kube-controller-manager-…                     13m          88Mi
kube-system          kube-proxy-qkgb4                              2m           37Mi
kube-system          kube-scheduler-mlzoomcamp-2026-control-plane  11m          44Mi
kube-system          metrics-server-76558b4bb9-flnz6               24m          12Mi
local-path-storage   local-path-provisioner-75f7fc7dc5-j65cx       1m           39Mi
```

How to read it:

- **CPU in millicores:** `1000m` = 1 CPU core. With no load, the API uses `3m` (0.3% of a core).
- **The HPA percentage is relative to the Pod's CPU request**, not to the whole machine: 3m ÷ 100m request = **3%**. Within ~15 s the HPA changed from `<unknown>/20%` to `cpu: 3%/20%`.
- **Memory:** the API uses **94Mi**, more than its `64Mi` request but under the `256Mi` limit. The request is only what the scheduler reserves, so this is allowed. Raising the request to about 128Mi would match real usage.
- **Most usage is Kubernetes itself:** the control plane (`kube-apiserver`, `etcd`, …) uses far more than the application.

##### Result with metrics-server — scaling up

The same load test as above: 150 s, 8 parallel workers, 94,284 requests through `kubectl port-forward service/subscription`. HPA and `kubectl top pods`, every 15 s:

```text
t=0s    cpu: 3%/20%    replicas=1   vkm6c   4m
t=15s   cpu: 4%/20%    replicas=1   vkm6c   76m
t=30s   cpu: 76%/20%   replicas=1   vkm6c   500m      ← hits the 500m CPU limit
t=45s   cpu: 500%/20%  replicas=3   vkm6c   470m   8nsdg 2m   hrs4z 2m   ← scaled up
t=90s   cpu: 163%/20%  replicas=3   vkm6c   495m   8nsdg 2m   hrs4z 2m
t=150s  cpu: 166%/20%  replicas=3   vkm6c   496m   8nsdg 1m   hrs4z 1m
```

```text
Normal  SuccessfulRescale  horizontal-pod-autoscaler  New size: 3; reason: cpu resource utilization (percentage of request) above target
```

What happened:

1. **The HPA reacted within ~30 s.** CPU went from 3% to 500% of the request. The HPA computes `replicas = ceil(1 × 500% / 20%) = 25`, and limits it to `maxReplicas: 3`, so it went straight to **3**.
2. **The Pod was throttled at 500m.** That's the `limits.cpu: 500m` in `deployment.yaml`: Kubernetes doesn't let the container use more than half a core.
3. **The new Pods got no traffic.** They used 1–2m CPU while the original Pod stayed at ~500m. This is because of `kubectl port-forward`: even when pointed at a Service, it **picks one Pod and connects only to it**, without load balancing. All requests went to `vkm6c`.
4. **Average CPU dropped to 166%** only because two idle Pods were added: (496 + 1 + 1) ÷ 3 ÷ 100m ≈ 166%. It's still far above 20%, so the HPA stays at its maximum of 3.

In a real cluster, traffic arrives through the Service's ClusterIP (from other Pods) or a LoadBalancer/Ingress (from outside). These spread requests across all matching Pods, so each Pod would get about a third of the load. To see that locally, send the load from inside the cluster, to the service's ClusterIP:

```bash
kubectl run load --rm -it --image=busybox --restart=Never --context kind-mlzoomcamp-2026 -- \
  sh -c 'while true; do wget -q -O- --post-data="{\"lead_source\":\"organic_search\",\"number_of_courses_viewed\":4,\"annual_income\":80304.0}" \
         --header="Content-Type: application/json" http://subscription/predict > /dev/null; done'
```

##### Scaling down

When the load stops, the HPA doesn't remove Pods right away. It waits for a **5-minute stabilization window** (the default for scaling down) so a short pause in traffic doesn't remove Pods that would be needed again moments later.

Right after the load stopped, `kubectl top` showed all 3 Pods back to almost no CPU (4–5m), while the HPA was still waiting out its window:

![kubectl top pods: 3 idle subscription Pods after the load test; kubectl top nodes for the kind Node](images/metrics-top-after-scaling.png)

Watch it with:

```bash
kubectl get hpa subscription-hpa --watch --context kind-mlzoomcamp-2026
```

Observed after the load test ended:

```text
cpu: 4%/20%   replicas=3      ← load stopped; CPU back under target right away
cpu: 6%/20%   replicas=3      ← waiting out the 5-minute window
cpu: 4%/20%   replicas=1      ← ~5 min after the load stopped
```

```text
Normal  SuccessfulRescale  New size: 3; reason: cpu resource utilization (percentage of request) above target
Normal  SuccessfulRescale  New size: 1; reason: All metrics below target
```

Full cycle: **1 → 3 Pods about 30 s after the load started, and 3 → 1 about 5 minutes after it stopped.** Scaling up is fast to protect the service; scaling down is slow to avoid adding and removing Pods over and over.

##### Conclusion

- **Autoscaling depends on the cluster's setup, not only on the manifest.** The HPA was configured correctly from the start, but it didn't scale at all, even under 46,515 requests, until metrics-server was installed. Without CPU measurements the HPA has nothing to act on.
- **Once it could read CPU usage, it worked as designed.** It scaled the API from 1 to 3 Pods within about 30 seconds under load, and back to 1 about 5 minutes after the load stopped.
- **`kubectl port-forward` isn't a load balancer.** It sends all traffic to a single Pod, so the new Pods sat idle while the first one hit its CPU limit. Testing autoscaling properly means sending the load from inside the cluster, where the Service spreads requests across all Pods.
- **Measure before setting resources.** `kubectl top` showed the API using 94Mi of memory against a 64Mi request, which makes metrics-server useful for sizing Pods even without autoscaling.

</details>

## Question 9 — reflection

> Describe one practical idea you took from this module.

The most practical idea for me is that Kubernetes automates running, scaling and healing containerized applications across a cluster of machines, turning a set of containers into a reliable production system.

## Clean up

```bash
kind delete cluster --name mlzoomcamp-2026
docker rmi zoomcamp-model:2026-hw10
```

## Troubleshooting

| Symptom | Cause / fix |
|---------|-------------|
| `failed to get docker info … docker.sock: no such file or directory` | The selected Docker engine isn't running. `docker context use kiri` (or start the selected one) |
| Different probability | Old image. Compare `model_sha256` from `/health` with `1646bbdc…29f1`, rebuild with `--no-cache`, and run `kind load` again |
| Pod in `ErrImagePull` / `ImagePullBackOff` | Image not loaded into kind (Q5), or the tag doesn't match `deployment.yaml` |
| Port 9696 already in use | An old container or port-forward is still running. Check with `docker ps` and stop it |
| `kubectl: unknown flag: --context kind-…` | zsh variable not split into words. Use `--context=kind-mlzoomcamp-2026` |
| HPA target `cpu: <unknown>/20%`, never scales | No metrics-server in kind. See [metrics-server](#metrics-server) |
| HPA scaled up but new Pods stay idle | `kubectl port-forward` sends all traffic to one Pod. Send load from inside the cluster instead |
| uv warning about `VIRTUAL_ENV` | A virtual environment from another folder is active. Run `deactivate` |

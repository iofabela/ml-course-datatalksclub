# AWS Deploy Guide: EC2 → ECR → Lambda (learning, test only)

A hands-on guide to deploy the Homework 9 hair classifier to AWS **by yourself**, in the console.
Optional and not graded. The goal is to understand each service.

- **Region:** `us-east-2` (Ohio). Check the region selector (top right) on **every** console page.
- **Architecture:** `arm64` everywhere (EC2 Graviton + Lambda arm64).
- **Names used:** image/repo/function `mlzoomcamp-2026-serverless`, handler `lambda_function.lambda_handler`.
- Each step has: **Concept** → **Do it** → **Check**. 📖 = official doc for that step.

> Console screens change over time. If a button name differs slightly, look for the closest one.
> Steps marked *(console UI)* are not shown in the AWS docs I linked; they show the CLI only.

---

## 0. Big picture

```
Your Device (code) ─scp─▶  EC2 (build image)  ──push──▶  ECR (store image)
                                                            │
                                    Lambda (runs the image) ◀┘
                                         ▲
                       Function URL (HTTP) / Console Test
```

| Service | What it is | Role here |
|---|---|---|
| **IAM** | Who can do what (users, roles, policies) | Lets EC2 push to ECR without access keys |
| **EC2** | A virtual machine | Linux builder for the Docker image |
| **ECR** | Private Docker registry | Stores the image |
| **Lambda** | Runs code on demand, pay per call | Runs `lambda_handler` from the image |
| **CloudWatch** | Logs and metrics | See prints, errors, durations |

**Why build on EC2?** It's a Linux machine *inside* AWS, so the push to ECR is fast (the image is ~340 MB) and you learn EC2 basics along the way.

### Before anything: a budget alert 💸

**Concept:** AWS charges for what is running. A budget emails you before surprises.
**Do it:** Billing and Cost Management → **Budgets** → **Create budget** → **Use a template (simplified)** → **Zero spend budget** → your email → **Create budget**.
**Check:** the budget appears in the list.
📖 https://docs.aws.amazon.com/cost-management/latest/userguide/budget-templates.html

> Don't do daily work as the **root user**. Use an IAM user or IAM Identity Center user with admin rights.

---

## 1. IAM role for the EC2 builder

**Concept:** An **IAM role** is a set of permissions that a *service* can assume. When you attach a role to an EC2 instance (as an **instance profile**), programs on that machine get **temporary credentials** automatically, so you never copy access keys onto the server.

**Do it:** IAM → **Roles** → **Create role**

1. Trusted entity: **AWS service** → Use case: **EC2** → Next
2. Permissions: search and check `AmazonEC2ContainerRegistryPowerUser` (read/write images, can't delete repos) → Next
3. Role name: `ec2-ecr-builder` → **Create role**

**Check:** the role shows the policy `AmazonEC2ContainerRegistryPowerUser`.
📖 https://docs.aws.amazon.com/AmazonECR/latest/userguide/security-iam-awsmanpol.html
📖 https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/iam-roles-for-amazon-ec2.html

---

## 2. ECR repository

**Concept:** A **repository** holds versions of one image. Each pushed image has:

- a **tag** (`latest`, `v1`): a movable label, and
- a **digest** (`sha256:...`): a fingerprint of the exact content. It never changes, which is why the homework says to deploy by **immutable digest**.

**Do it:** ECR → **Private registry → Repositories** → **Create repository**

- Name: `mlzoomcamp-2026-serverless`
- Leave the other options as default → **Create**

**Check:** the repo URI looks like `<ACCOUNT_ID>.dkr.ecr.us-east-2.amazonaws.com/mlzoomcamp-2026-serverless`.
Tip: the repo has a **View push commands** button. Compare it with step 4.

---

## 3. EC2: the builder machine

### 3.1 Launch the instance

**Concept:** An EC2 instance is a VM. The **AMI** is its OS image, the **instance type** is CPU/RAM, the **security group** is its firewall, and **EBS** is its disk.

**Do it:** EC2 → **Launch instance**

| Field | Value | Why |
|---|---|---|
| Name | `hw9-builder` | |
| AMI | **Amazon Linux 2023** (64-bit **Arm**) | Comes with AWS CLI and EC2 Instance Connect |
| Instance type | **t4g.small** (Graviton, arm64, 2 GB) | Builds an arm64 image natively, matching Lambda arm64 |
| Key pair | Create new → `hw9-key` (.pem) → save it in `~/.ssh/`, **never inside the repo** | Needed for `scp`/`ssh` from your device |
| Network settings | Allow SSH from **My IP** | Only you can connect |
| Storage | **20 GiB** gp3 | The 8 GiB default is tight for Docker builds |
| Advanced details → **IAM instance profile** | `ec2-ecr-builder` | Step 1 role |
| Advanced details → **Credit specification** | **Standard** | No surprise charges; Unlimited may bill surplus CPU when you terminate |

**Advanced details:** change only **IAM instance profile** and **Credit specification**; leave everything else at its default.

→ **Launch instance**.

> 💰 Not free once running. Costs are small per hour, but **terminate it when done** (step 9). Check the "Free tier eligible" label in the instance type list for your account.

**Check:** Instance state **Running** and Status checks **passed**. Copy the **Public IPv4 address**.
📖 https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/attach-iam-role.html
📖 https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/burstable-performance-instances.html (credit specification)

### 3.2 Connect

Option A, browser (easiest): select the instance → **Connect** → **EC2 Instance Connect** → **Connect**.
Option B, from your device terminal:

```bash
chmod 400 ~/.ssh/hw9-key.pem
ssh -i ~/.ssh/hw9-key.pem ec2-user@<PUBLIC_IP>
```

📖 https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/connect-linux-inst-eic.html

### 3.3 Install Docker (on EC2)

```bash
sudo yum update -y
sudo yum install -y docker
sudo service docker start
sudo usermod -a -G docker ec2-user
exit            # log out and connect again so the group applies
docker info     # after reconnecting: works without sudo
```

📖 https://docs.aws.amazon.com/AmazonECS/latest/developerguide/create-container-image.html

![Installing Docker on Amazon Linux 2023 (arm64 packages)](images/01-ec2-install-docker.png)

### 3.4 Copy the project files to EC2

On EC2: `mkdir -p ~/app`
On your **Device**, from `homeworks/09_serverless/`:

```bash
scp -i ~/.ssh/hw9-key.pem \
  Dockerfile .dockerignore requirements-lambda.txt lambda_function.py \
  hair_classifier_v1.onnx hair_classifier_v1.onnx.data \
  ec2-user@<PUBLIC_IP>:~/app/
```

> Replace `<PUBLIC_IP>` **including the `< >`** with the instance's **Public IPv4 address** (EC2 → Instances), not your own IP.
> Run it from `homeworks/09_serverless/`; otherwise `scp` says `stat local "Dockerfile": No such file or directory`.
> On the first connection, answer `yes` to the host fingerprint question.

*Alternative (faster, learn* `curl` *on servers):* scp only the 4 small files, then download the model on EC2:

```bash
cd ~/app
BASE=https://github.com/alexeygrigorev/large-datasets/releases/download/hairstyle
curl -LO $BASE/hair_classifier_v1.onnx
curl -LO $BASE/hair_classifier_v1.onnx.data
```

**Check:** `ls -lh ~/app` shows the files, and `.onnx.data` is ~77 MB (`.dockerignore` starts with a dot, so `ls -la` shows it).

![Project files uploaded to ~/app on EC2](images/02-ec2-files-uploaded.png)

### 3.5 Build and test the image on EC2

**Concept:** `--provenance=false` is **required for Lambda**. Without it, BuildKit adds an attestation manifest that Lambda can't use. Lambda also accepts only **single-architecture** images.

> ⚠️ **arm64 needs `onnxruntime==1.32.0`** in `requirements-lambda.txt` (not the homework's 1.23.2).
> Lambda arm64 doesn't provide `/sys/devices/system/cpu/possible`, and onnxruntime 1.23.2 aborts at start-up
> (see [Troubleshooting](#troubleshooting)). The fix is [onnxruntime PR #28230](https://github.com/microsoft/onnxruntime/pull/28230). Same prediction: 0.727697.

```bash
cd ~/app
docker buildx build --platform linux/arm64 --provenance=false -t mlzoomcamp-2026-serverless .
```

> If you get `'buildx' is not a docker command`, use `docker build -t mlzoomcamp-2026-serverless .`
> On this native arm64 machine the classic builder creates a single-arch image without provenance.

Test it locally, exactly like on Kiri:

```bash
docker run -d --rm -p 9000:8080 --name hair mlzoomcamp-2026-serverless
curl -s -X POST http://localhost:9000/2015-03-31/functions/function/invocations \
  -d '{"image_url": "https://habrastorage.org/webt/yf/_d/ok/yf_dokzqy3vcritme8ggnzqlvwa.jpeg"}'
docker stop hair
```

**Check:** `"statusCode": 200` and `straight_probability` ≈ **0.728** (same as Q4/Q6).
📖 https://docs.aws.amazon.com/lambda/latest/dg/python-image.html

---

## 4. Push the image to ECR (on EC2)

**Concept:** Docker must **log in** to ECR first. The login token comes from your IAM role and is valid for **12 hours**. Then you **tag** the local image with the repo URI and **push**.

```bash
REGION=us-east-2
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
REPO=$ACCOUNT_ID.dkr.ecr.$REGION.amazonaws.com/mlzoomcamp-2026-serverless

aws ecr get-login-password --region $REGION \
  | docker login --username AWS --password-stdin $ACCOUNT_ID.dkr.ecr.$REGION.amazonaws.com

docker tag mlzoomcamp-2026-serverless:latest $REPO:latest
docker push $REPO:latest
```

**Check:** the last line prints `latest: digest: sha256:...`. In the ECR console, the repo shows the image with its **Image digest**. Copy it.
📖 https://docs.aws.amazon.com/AmazonECR/latest/userguide/docker-push-ecr-image.html

> No access keys were configured: `aws` used the EC2 role from step 1. That's the instance profile in action.
> If the browser terminal reconnects, the variables are lost: run the 3 variable lines again.

![Local test on EC2 (0.727697), then push to ECR with the new digest](images/03-ec2-test-and-push-ecr.png)

---

## 5. Create the Lambda function

**Concept:**

- A **container image function** runs your image. Lambda calls `CMD ["lambda_function.lambda_handler"]`.
- The **execution role** is what the *function* may do. Basic permissions = write logs to CloudWatch.
- The image **architecture must match** the function architecture (arm64 here).
- **Cold start:** the first call starts the container, which imports the code and creates the `InferenceSession` at module level. **Warm** calls reuse it, so they're fast.
- Defaults are **128 MB** memory and **3 s** timeout. Too small for an 80 MB ONNX model.

**Do it** *(console UI)*: Lambda → **Create function**

1. Choose **Container image**
2. Function name: `mlzoomcamp-2026-serverless`
3. Container image URI → **Browse images** → repository `mlzoomcamp-2026-serverless` → select the image (digest) → **Select image**
4. Architecture: **arm64**
5. Permissions: **Create a new role with basic Lambda permissions**
6. **Create function**

> **Execution role, least privilege:** don't reuse broad roles like `PowerUserRole` or `AccountFullAccessRole`.
> If the function already exists with one, go to **Configuration → General configuration → Edit → Create new role**:
> AWS service **Lambda** + policy **`AWSLambdaBasicExecutionRole`** (CloudWatch logs only), e.g. `mlzoomcamp-2026-serverless-lambda-role`.
> Then refresh the selector, pick it and **Save**.

Then: **Configuration** → **General configuration** → **Edit** → Memory **1024 MB**, Timeout **30 sec** → **Save**.

**Check:** the function state goes **Pending → Active** (Lambda optimizes the image first, so wait a minute).

![Lambda configuration: 1024 MB memory, 30 s timeout](images/04-lambda-configuration.png)
📖 https://docs.aws.amazon.com/lambda/latest/dg/images-create.html
📖 https://docs.aws.amazon.com/lambda/latest/dg/foundation-arch.html
📖 https://docs.aws.amazon.com/lambda/latest/dg/configuration-memory.html · https://docs.aws.amazon.com/lambda/latest/dg/configuration-timeout.html

---

## 6. Test in the console + read the logs

**Do it:** **Test** tab → Create new event `hair-sample`:

```json
{"image_url": "https://habrastorage.org/webt/yf/_d/ok/yf_dokzqy3vcritme8ggnzqlvwa.jpeg"}
```

→ **Test**. Run it **twice**.

**Check:**

- Response `statusCode: 200`, body `straight_probability` ≈ **0.728**.
- In the log output (or **Monitor → View CloudWatch logs**, log group `/aws/lambda/mlzoomcamp-2026-serverless`), the `REPORT` line shows:
  - 1st run: **Init Duration** present (cold start: model loading)
  - 2nd run: no Init Duration and lower **Duration** (warm)
  - **Max Memory Used**: compare it with the 1024 MB you set
- **Summary → Code SHA-256** equals the digest you pushed. That's how you confirm which image Lambda runs.

![Lambda console test: statusCode 200, straight_probability 0.727697, Code SHA-256 = pushed digest](images/05-lambda-test-success.png)

### Troubleshooting

| What you see | Cause | Fix |
|---|---|---|
| `Runtime.ExitError` / `signal: aborted`, log shows `Error in cpuinfo: failed to parse ... /sys/devices/system/cpu/possible` and `Attempt to use DefaultLogger but none has been registered` | onnxruntime 1.23.2 crashes on **Lambda arm64**, which has no CPU sysfs lists | `onnxruntime==1.32.0` in `requirements-lambda.txt`, rebuild, push, **Deploy new image** (step 8). Or use x86_64 everywhere |
| Same error after the fix | Lambda still runs the **old digest** | **Image** tab: the URI must end with the new `@sha256:...`. If not, use **Deploy new image** |
| `Task timed out after 3.00 seconds` | Default timeout | Configuration → General configuration → Timeout **30 s** |
| `Runtime.InvalidEntrypoint` / `exec format error` | Function architecture ≠ image architecture | Both **arm64** (or both x86_64) |

---

## 7. Call it over HTTP: Function URL

**Concept:** A **Function URL** gives the function its own HTTPS endpoint, with no API Gateway needed. The request arrives in **payload format 2.0**, where your JSON comes as a **string in** `body`. That's why `lambda_function.py` has:

```python
if isinstance(event.get("body"), str):
    payload = json.loads(event["body"])
```

**Do it:** **Configuration** tab → left menu **Function URL** → **Create function URL** → Auth type **NONE** (public, test only) → **Save**.
The URL doesn't exist until you create it. Afterwards it shows in **Configuration → Function URL** and in the **Function overview** panel.
From your device:

```bash
curl -s -X POST 'https://<url-id>.lambda-url.us-east-2.on.aws/' \
  -H 'content-type: application/json' \
  -d '{"image_url": "https://habrastorage.org/webt/yf/_d/ok/yf_dokzqy3vcritme8ggnzqlvwa.jpeg"}'
```

**Check:** you get `{"straight_probability": 0.727697, "straight": true}`. It's shorter than the console test: the Function URL turns `statusCode`/`headers` into the real HTTP response and returns only `body`.

![Calling the Function URL with curl from the device (URL ID redacted)](images/06-function-url-curl.png)

> ⚠️ `NONE` = anyone with the URL can call it (and you pay). Delete the URL after testing. `AWS_IAM` is the secure option (signed requests).

*API Gateway (what the homework mentions):* an **HTTP API** with a Lambda integration does the same job and adds routes, throttling and custom domains. Learn it next, once the Function URL works.
📖 https://docs.aws.amazon.com/lambda/latest/dg/urls-configuration.html · https://docs.aws.amazon.com/lambda/latest/dg/urls-invocation.html

---

## 8. Update flow (when you change the code)

**Concept:** when you create or update the function, Lambda **resolves the tag to a digest**. Pushing a new `:latest` does **not** update the function by itself.

1. Change `lambda_function.py` and copy it to EC2 (`scp`)
2. Rebuild (3.5) and push (4). Note the **new digest**
3. Lambda → **Image** tab → **Deploy new image** → **Browse images** → select the new digest → **Save** *(console UI)*

CLI equivalent (for later):

```bash
aws lambda update-function-code --function-name mlzoomcamp-2026-serverless --image-uri $REPO@sha256:<digest> --publish
```

> Building on your device with Kiri instead of EC2? Add the same flags:
> `docker --context kiri buildx build --platform linux/arm64 --provenance=false -t mlzoomcamp-2026-serverless .`

---

## 9. Cleanup checklist 🧹 (do it the same day)

Region **us-east-2** on every page.

### Required: these can charge you or expose the function

| # | Resource | Where / how | Why |
|---|---|---|---|
| 1 | **EC2 instance** `hw9-builder` → **Instance state → Terminate** | EC2 → Instances | 💰 billed **per hour**, do it first |
| 2 | **EBS volumes**: check none are left (the root volume has *Delete on termination*) | EC2 → Elastic Block Store → Volumes | 💰 per GB-month |
| 3 | **Elastic IPs / Snapshots**: check none exist (we didn't create any) | EC2 → Elastic IPs · Snapshots | 💰 if present |
| 4 | **Function URL** → Delete | Lambda → function → Configuration → Function URL | Public with auth `NONE`: anyone with the URL can invoke it on your bill |
| 5 | **ECR repository** `mlzoomcamp-2026-serverless` (deletes its images) | ECR → Repositories → Delete | 💰 storage, ~340 MB per image (cents/month) |

### Optional: free or practically free, keep them if you'll reuse them

| Resource | Cost | Note |
|---|---|---|
| **Lambda function** `mlzoomcamp-2026-serverless` | Free while nobody calls it | Delete it if you deleted the ECR image, or it can't start again |
| **Log group** `/aws/lambda/mlzoomcamp-2026-serverless` | Free tier covers 5 GB; this is a few KB | Default retention is *Never expire*: delete it or set retention (Actions → Edit retention) to keep things tidy |
| **IAM roles** `ec2-ecr-builder-IAM`, `mlzoomcamp-2026-serverless-lambda-role` | Free | Narrow permissions (ECR push / logs), only usable by EC2 / Lambda. **Never delete** pre-existing roles like `PowerUserRole` |
| **Security group** `launch-wizard-1` | Free | Not attached to anything once the instance is gone; delete only after step 1 |
| **Key pair** `hw9-key` | Free | AWS keeps only the public key. Keep `~/.ssh/hw9-key.pem` to reuse it; if you delete it, also run `ssh-keygen -R <instance-ip>` |
| **Budget** | Free | **Keep it**: it protects future experiments |

**Final check (next day):** EC2 dashboard shows **0 running instances**, no volumes or Elastic IPs, the Function URL is gone, and **Billing → Bills** only shows cents for the EC2 hours and ECR storage.

---

## 10. What I learned

| Service | One-line summary |
|---|---|
| IAM role / instance profile | Gives a machine temporary permissions with no keys stored on it |
| EC2 | A Linux VM; AMI + instance type + security group + EBS |
| ECR | Private registry; tags move, **digests are immutable** |
| Lambda (container image) | Runs `CMD` handler; arch must match; Pending → Active; tag → digest |
| Cold vs warm start | Load the model at module level so warm calls reuse it |
| Function URL | Simplest HTTPS endpoint; body arrives as a string (payload 2.0) |
| CloudWatch | `REPORT` line = Duration, Init Duration, Max Memory Used |

📖 Main docs: [Lambda Python container images](https://docs.aws.amazon.com/lambda/latest/dg/python-image.html) · [ECR push](https://docs.aws.amazon.com/AmazonECR/latest/userguide/docker-push-ecr-image.html) · [Lambda images](https://docs.aws.amazon.com/lambda/latest/dg/images-create.html) · [Function URLs](https://docs.aws.amazon.com/lambda/latest/dg/urls-configuration.html)

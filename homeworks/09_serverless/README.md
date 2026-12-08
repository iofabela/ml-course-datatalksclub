# Homework 9: Serverless Deep Learning

**The notebook to submit is [`09_serverless.ipynb`](09_serverless.ipynb).** It packages a hair-style classifier (ONNX, `straight = 1`) as an AWS Lambda handler, runs it locally and inside the Lambda container, and holds the answers to Questions 1–6.

## Files

| File | Purpose |
| --- | --- |
| [`09_serverless.ipynb`](09_serverless.ipynb) | **Homework submission** (Questions 1–6). |
| [`lambda_function.py`](lambda_function.py) | Lambda handler: downloads the image, preprocesses it, runs ONNX inference. |
| [`smoke_test.py`](smoke_test.py) | Local test of the handler without Docker. |
| [`Dockerfile`](Dockerfile) | Lambda container image (`public.ecr.aws/lambda/python:3.13`). |
| [`requirements.txt`](requirements.txt) | Pinned dependencies given by the homework. |
| [`requirements-lambda.txt`](requirements-lambda.txt) | Container dependencies (`pip`), exported from `uv.lock`, except `onnxruntime==1.32.0` (needed on Lambda arm64, see below). |
| `pyproject.toml`, `uv.lock`, `.python-version` | Standalone uv project (Python 3.13). |
| `hair_classifier_v1.onnx` + `.onnx.data` | Reference model (graph + weights; must stay side by side). The `.onnx.data` file is git-ignored. |
| [`AWS_DEPLOY_GUIDE.md`](AWS_DEPLOY_GUIDE.md) | Optional, not graded: deploy to AWS (EC2 → ECR → Lambda), step by step. |
| [`images/`](images/) | Screenshots of the AWS deployment (account details redacted). |

## How to run

You need [uv](https://docs.astral.sh/uv/) and a Docker-compatible engine (Kiri, Docker Desktop or Colima).

**1. Create the environment.** This is a standalone project, excluded from the root uv workspace:

```bash
cd homeworks/09_serverless
uv sync
```

**2. Get the model and the sample image** (skip if already present):

```bash
BASE=https://github.com/alexeygrigorev/large-datasets/releases/download/hairstyle
curl -LO $BASE/hair_classifier_v1.onnx
curl -LO $BASE/hair_classifier_v1.onnx.data
curl -L -o sample.jpeg https://habrastorage.org/webt/yf/_d/ok/yf_dokzqy3vcritme8ggnzqlvwa.jpeg
```

**3. Questions 1–4: run the notebook.** In VS Code, select `homeworks/09_serverless/.venv` as the kernel.

**4. Test the handler without Docker:**

```bash
uv run python smoke_test.py
```

**5. Questions 5–6: build and invoke the Lambda container.** With Kiri, prefix the commands with `docker --context kiri`:

```bash
docker build -t mlzoomcamp-2026-serverless .
docker run --rm -p 9000:8080 mlzoomcamp-2026-serverless
```

In a second terminal:

```bash
curl -s -X POST http://localhost:9000/2015-03-31/functions/function/invocations \
  -H 'Content-Type: application/json' \
  -d '{"image_url": "https://habrastorage.org/webt/yf/_d/ok/yf_dokzqy3vcritme8ggnzqlvwa.jpeg"}'
```

On an ARM device (e.g. Apple Silicon) the image is `linux/arm64`. To push it to AWS Lambda, build with `--provenance=false` (see [`AWS_DEPLOY_GUIDE.md`](AWS_DEPLOY_GUIDE.md)).

## Results

| Question | Value |
| --- | ---: |
| Q1: ONNX output node name | `output` |
| Q2: `prepare_image` target size | 200x200 |
| Q3: `tensor[0, 0, 0, 0]` after preprocessing | -1.056 |
| Q4: local ONNX probability (`straight`) | 0.728 |
| Q5: Dockerfile base image | `public.ecr.aws/lambda/python:3.13` |
| Q6: `straight_probability` from the container | 0.728 |

Q6 matches Q4 because both use the same model, image, preprocessing and CPU execution provider. The container returned:

```json
{"statusCode": 200, "headers": {"Content-Type": "application/json"},
 "body": "{\"straight_probability\": 0.727697, \"straight\": true}"}
```

## AWS deployment (optional, not graded)

Deployed to AWS Lambda in `us-east-2` following [`AWS_DEPLOY_GUIDE.md`](AWS_DEPLOY_GUIDE.md): image built on an EC2 Graviton instance (`t4g.small`, arm64), pushed to ECR, run as an arm64 Lambda container function (1024 MB, 30 s) and called through a Function URL.

| Stage | Result |
| --- | --- |
| Lambda console test | `statusCode` 200, `straight_probability` 0.727697 |
| Function URL (`curl` from the device) | `{"straight_probability": 0.727697, "straight": true}` |

![Lambda console test: statusCode 200, straight_probability 0.727697](images/05-lambda-test-success.png)

![Calling the Function URL with curl (URL ID redacted)](images/06-function-url-curl.png)

**Lambda arm64 and ONNX Runtime.** With the homework's `onnxruntime==1.23.2`, the function aborted at start-up (`Runtime.ExitError`). Lambda arm64 doesn't provide `/sys/devices/system/cpu/possible`, and that version crashes when it can't read it (`Attempt to use DefaultLogger but none has been registered`). The fix is in [onnxruntime PR #28230](https://github.com/microsoft/onnxruntime/pull/28230), so `requirements-lambda.txt` uses **`onnxruntime==1.32.0`**. It gives the same prediction (0.727697). The graded answers above use 1.23.2 locally. Running `uv export` again would restore 1.23.2, so keep this line when regenerating the file.

After testing, remove the billable resources (EC2 instance, EBS volume, Function URL, ECR repository) with the cleanup checklist in step 9 of the guide. The IAM roles, security group, key pair and log group are free, so they're optional.

## Practical idea from this module

Deploy in stages and verify each stage with the same input before moving to the next one:

1. **Local** (notebook): checks that the model and preprocessing work.
2. **Handler** (`smoke_test.py`): checks that `lambda_handler` works as plain Python.
3. **Container** (Lambda base image + Runtime Interface Emulator): checks that it works packaged, on Linux.
4. **AWS** (EC2 → ECR → Lambda): checks that it works in the cloud.

Every stage gave the same prediction for the sample image (≈0.728). Any difference would point directly at the layer that changed: code, packaging or cloud configuration.

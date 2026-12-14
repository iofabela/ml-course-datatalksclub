# Serverless Deep Learning: ML Models on AWS Lambda

Workshop notes for **Module 9 (Serverless)** of ML Zoomcamp, adapted from the course workshop
[mlzoomcamp-serverless](https://github.com/alexeygrigorev/workshops/tree/main/mlzoomcamp-serverless)
to this repository: its folder names, the `kiri` Docker context, arm64 images and the `us-east-2` region.

The course uses ONNX Runtime instead of TF-Lite, because TF-Lite is hard to build for Amazon Linux.
Keras and PyTorch models are converted to ONNX and served from a Lambda container image.

## Plan

1. Train a scikit-learn churn model.
2. Create a simple Lambda function in the console and invoke it with boto3.
3. Package the model in a Docker image and test it locally.
4. Push the image to ECR and deploy it as a Lambda function.
5. Convert a Keras model to ONNX and serve it.
6. Serve a PyTorch model exported to ONNX.

## Project structure

```
lesson-09/workshop/
├── README.md
├── images/                          # screenshots used in this README
├── lambda-ONNX/                     # scikit-learn churn model (sections 1–4)
│   ├── sklearn/train.py             # trains the model -> models/model.bin
│   ├── models/model.bin
│   ├── lambda_function.py
│   ├── Dockerfile
│   ├── pyproject.toml, uv.lock      # image dependencies (boto3 is dev-only)
│   ├── test.py                      # calls the local container
│   ├── invoke.py                    # calls the deployed function with boto3
│   └── publish.sh                   # build, log in, tag and push to ECR
├── lambda-Keras/                    # Keras clothing model via ONNX (section 5)
│   ├── models/                      # .keras, SavedModel, .onnx (git-ignored)
│   ├── converted-saved-model.py     # .keras -> SavedModel
│   ├── onnx-runtime.ipynb           # try the ONNX model in a notebook
│   ├── lambda_function.py
│   ├── Dockerfile
│   └── test.py
└── lambda-Pytorch/                  # PyTorch MobileNetV2 via ONNX (section 6)
    ├── models/clothing_classifier_mobilenet_v2_latest.onnx
    ├── lambda_function.py
    ├── Dockerfile
    └── test.py
```

> The `lambda-ONNX` folder holds the **scikit-learn** model (pickled in `model.bin`), not an ONNX model.
> The name follows the course's progression toward ONNX.

## Prerequisites

- An AWS account and the [AWS CLI](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html), configured with `aws configure` or `aws login`.
- [uv](https://docs.astral.sh/uv/) for Python environments.
- Docker. This project uses a Docker context named **`kiri`**.

### The `kiri` Docker context

Each Docker context is a separate engine with its own images. An image built in `kiri` doesn't exist in
`colima`, `desktop-linux` or any other context. Point **every** command at the same context:

```bash
docker context ls                 # the active context has a *
export DOCKER_CONTEXT=kiri        # this terminal only
# or
docker context use kiri           # make kiri the default everywhere
```

`docker login` is the exception: credentials are stored on your machine in `~/.docker/config.json`,
and every context shares them.

The `kiri` engine runs on **arm64** (`aarch64`), so the images are arm64,
and **every Lambda function must use the `arm64` architecture**.

## 1. Train the scikit-learn model

```bash
cd lesson-09/workshop/lambda-ONNX
uv run python sklearn/train.py
```

This downloads the Telco churn dataset, trains a `DictVectorizer` + `LogisticRegression` pipeline
and saves it to `lambda-ONNX/models/model.bin`.

## 2. A simple Lambda function

In the AWS console: **Lambda → Create function → Author from scratch**:

- Name: `churn-prediction`
- Runtime: Python 3.13
- Paste a handler that reads `event['customer']` and returns a fixed probability (`0.56`), to check the wiring first.

Invoke it from your machine with boto3 ([invoke.py](lambda-ONNX/invoke.py)):

```python
lambda_client = boto3.client('lambda')

response = lambda_client.invoke(
    FunctionName='churn-prediction',
    InvocationType='RequestResponse',
    Payload=json.dumps(customer)
)
```

```bash
cd lesson-09/workshop/lambda-ONNX
uv run invoke.py
```

![Invoking the simple function with boto3](images/01-lambda-invoke-boto3.png)

## 3. Lambda with Docker: running locally

scikit-learn and its dependencies exceed Lambda's 250 MB limit for ZIP packages, so the code
ships as a container image instead (up to 10 GB).

[lambda_function.py](lambda-ONNX/lambda_function.py) loads the real model:

```python
model_path = Path(__file__).parent / 'models' / 'model.bin'

with open(model_path, 'rb') as f_in:
    pipeline = pickle.load(f_in)

def lambda_handler(event, context):
    customer = event['customer']
    prob = float(pipeline.predict_proba([customer])[0, 1])
    return {"churn_probability": prob, "churn": bool(prob >= 0.5)}
```

[Dockerfile](lambda-ONNX/Dockerfile):

```dockerfile
FROM public.ecr.aws/lambda/python:3.13

COPY pyproject.toml uv.lock ./
# uv is mounted only for this step, and --no-cache keeps its download cache out of the image
RUN --mount=from=ghcr.io/astral-sh/uv:latest,source=/uv,target=/bin/uv \
    uv pip install --system --no-cache -r <(uv export --format requirements-txt --no-dev)

COPY lambda_function.py ./
COPY models/model.bin ./models/

CMD ["lambda_function.lambda_handler"]
```

Compared with the course Dockerfile, this one makes the image smaller (**315 MB → 271 MB**):

- `--no-cache` keeps uv's download cache (about 316 MB uncompressed) out of the image.
- Mounting uv with `--mount` instead of `COPY` keeps the `uv` binary out of the image.
- `boto3` and `botocore[crt]` sit in the `dev` dependency group and are skipped with `--no-dev`.
  The Lambda base image already includes boto3, and only `invoke.py` needs it on your machine.

Build and run:

```bash
cd lesson-09/workshop/lambda-ONNX
docker --context kiri build --platform linux/arm64 --provenance=false -t churn-prediction-lambda .
docker --context kiri run --rm -p 8080:8080 churn-prediction-lambda
```

In another terminal:

```bash
uv run test.py
```

`test.py` sends a POST request with the customer to the Lambda emulator built into the base image:

```
http://localhost:8080/2015-03-31/functions/function/invocations
```

## 4. Deploy to AWS Lambda

### Create the ECR repository

```bash
aws ecr create-repository \
  --repository-name "mlzoomcamp/churn-prediction-lambda" \
  --region "us-east-2"
```

The registry URL has the form `<ACCOUNT_ID>.dkr.ecr.us-east-2.amazonaws.com`.

### Build, log in, tag and push

[publish.sh](lambda-ONNX/publish.sh) runs every step against `kiri` and stops at the first error:

```bash
set -e
export DOCKER_CONTEXT=kiri

ECR_URL=<ACCOUNT_ID>.dkr.ecr.us-east-2.amazonaws.com
REPO_URL=${ECR_URL}/mlzoomcamp/churn-prediction-lambda
LOCAL_IMAGE=churn-prediction-lambda
REMOTE_IMAGE=${REPO_URL}:v1

aws ecr get-login-password --region us-east-2 \
  | docker login --username AWS --password-stdin ${ECR_URL}

docker build --platform linux/arm64 --provenance=false -t ${LOCAL_IMAGE} .
docker tag ${LOCAL_IMAGE} ${REMOTE_IMAGE}
docker push ${REMOTE_IMAGE}
```

```bash
cd lesson-09/workshop/lambda-ONNX
bash publish.sh
```

- The `|` before `docker login` is required: the password goes through the pipe.
- `--provenance=false` makes buildx push a plain image manifest. Without it, Lambda can reject the
  image with *"image manifest, config or layer media type ... is not supported"*.

![The v1 image in ECR](images/07-ecr-image-v1.png)

### Create the function

**Lambda → Create function → Container image**:

- Name: `churn-prediction-docker`
- Container image URI: browse ECR and pick `mlzoomcamp/churn-prediction-lambda:v1`
- Architecture: **arm64**, to match the image
- After creating it: **Configuration → General configuration → Edit** → timeout **30 seconds**.
  The first call is slow because Lambda pulls and starts the image.

![Both functions: ZIP and container image](images/02-lambda-functions-list.png)

Test it in the **Test** tab with a `Customer` event:

![Test event](images/03-lambda-docker-test-event.png)

![Test result](images/04-lambda-docker-test-result.png)

### Updating the image

Lambda saves the image **digest** when it deploys, not the tag. Pushing a new image under the same tag
changes nothing until you redeploy. Use a new tag, so you can see which version is live and roll back:

```bash
# in publish.sh: REMOTE_IMAGE=${REPO_URL}:v2
bash publish.sh

aws lambda update-function-code \
  --function-name churn-prediction-docker \
  --image-uri <ACCOUNT_ID>.dkr.ecr.us-east-2.amazonaws.com/mlzoomcamp/churn-prediction-lambda:v2 \
  --region us-east-2
```

Each push leaves the previous image in ECR, where it costs a little storage.
An ECR lifecycle rule can delete old or untagged images.

## 5. TensorFlow / Keras models with ONNX

The model is the course's Keras clothing classifier: Xception, 299×299 input, 10 classes.
All commands below run **from `lesson-09/workshop/lambda-Keras`**, and every model file goes in
`models/`, which is git-ignored because the files are large (the SavedModel alone is about 160 MB).

### Download the model

```bash
cd lesson-09/workshop/lambda-Keras
mkdir -p models
wget -P models https://github.com/DataTalksClub/machine-learning-zoomcamp/releases/download/dl-models/clothing-model-new.keras
```

### Convert Keras → SavedModel → ONNX

Step 1, [converted-saved-model.py](lambda-Keras/converted-saved-model.py). Its paths are relative to
the script, so it works from any folder:

```python
MODELS_DIR = Path(__file__).parent / "models"

model = keras.models.load_model(MODELS_DIR / "clothing-model-new.keras")
model.export(str(MODELS_DIR / "clothing-model-new_savedmodel"))
```

```bash
uv run python converted-saved-model.py
```

Step 2, SavedModel → ONNX. `uv run --with tf2onnx` installs tf2onnx for this run only,
without adding it to the project:

```bash
uv run --with tf2onnx python -m tf2onnx.convert \
          --saved-model models/clothing-model-new_savedmodel \
          --opset 13 \
          --output models/clothing-model-new.onnx
```

If the conversion fails because tf2onnx doesn't support your TensorFlow version yet, download
the converted model instead:

```bash
wget -P models https://github.com/DataTalksClub/machine-learning-zoomcamp/releases/download/dl-models/clothing-model-new.onnx
```

### Try it with ONNX Runtime

[onnx-runtime.ipynb](lambda-Keras/onnx-runtime.ipynb) loads the model. Notebooks run from their own
folder, so the path is `models/...`. It needs `onnxruntime` in the environment (`uv add onnxruntime`).

```python
import onnxruntime as ort

session = ort.InferenceSession("models/clothing-model-new.onnx", providers=["CPUExecutionProvider"])
input_name = session.get_inputs()[0].name
output_name = session.get_outputs()[0].name
```

### Serve it from Lambda

[lambda_function.py](lambda-Keras/lambda_function.py) uses `keras-image-helper` to download and
preprocess the image with Xception's preprocessing at 299×299, then runs the session:

```python
preprocessor = create_preprocessor("xception", target_size=(299, 299))

def predict(url):
    X = preprocessor.from_url(url)
    result = session.run([output_name], {input_name: X})
    return dict(zip(classes, result[0][0].tolist()))
```

[Dockerfile](lambda-Keras/Dockerfile):

```dockerfile
FROM public.ecr.aws/lambda/python:3.13

RUN pip install onnxruntime keras-image-helper

COPY models/clothing-model-new.onnx models/clothing-model-new.onnx
COPY lambda_function.py ./

CMD ["lambda_function.lambda_handler"]
```

```bash
docker --context kiri build -t clothing-keras .
docker --context kiri run --rm -p 8080:8080 clothing-keras
```

![The Keras container running locally](images/05-keras-docker-run-local.png)

From the repo root, in another terminal:

```bash
uv run lesson-09/workshop/lambda-Keras/test.py
```

![Keras prediction: pants has the highest score](images/06-keras-test-local.png)

The values are raw scores (logits), not probabilities. The highest score is the predicted class.

## 6. PyTorch models with ONNX

PyTorch exports to ONNX directly with `torch.onnx.export(...)`. Download the pre-exported
MobileNetV2 model:

```bash
cd lesson-09/workshop/lambda-Pytorch
mkdir -p models
wget -P models https://github.com/DataTalksClub/machine-learning-zoomcamp/releases/download/dl-models/clothing_classifier_mobilenet_v2_latest.onnx
```

The serving code is the same as for Keras, except for preprocessing. This model expects a different input:

| | Keras (Xception) | PyTorch (MobileNetV2) |
|---|---|---|
| Input shape | `(batch, 299, 299, 3)`, channels last | `(batch, 3, 224, 224)`, channels first |
| Preprocessing | `"xception"` preset | scale to [0, 1], then ImageNet mean and std |

[lambda_function.py](lambda-Pytorch/lambda_function.py):

```python
def preprocess_pytorch_style(X):
    # X: shape (1, 224, 224, 3), dtype=float32, values in [0, 255]
    X = X / 255.0
    mean = np.array([0.485, 0.456, 0.406]).reshape(1, 3, 1, 1)
    std = np.array([0.229, 0.224, 0.225]).reshape(1, 3, 1, 1)
    X = X.transpose(0, 3, 1, 2)          # NHWC -> NCHW
    X = (X - mean) / std
    return X.astype(np.float32)

preprocessor = create_preprocessor(preprocess_pytorch_style, target_size=(224, 224))
```

To check what a model expects, print its inputs:

```python
[(i.name, i.shape) for i in session.get_inputs()]
# [('input', ['batch_size', 3, 224, 224])]
```

```bash
docker --context kiri build -t clothing-pytorch .
docker --context kiri run --rm -p 8080:8080 clothing-pytorch
uv run test.py        # from lambda-Pytorch, in another terminal
```

![PyTorch prediction: pants has the highest score](images/08-pytorch-test-local.png)

`pants` gets the highest score.

## Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| `failed to connect to the docker API ... colima` | The active context isn't `kiri` | `export DOCKER_CONTEXT=kiri` or `docker context use kiri` |
| `No such image` when tagging or pushing | The image was built in another context | Build, tag and push in the same context |
| `Connection refused` on `localhost:8080` | Container started with the wrong port, e.g. `-p 8000:8000` | `-p 8080:8080`. The right side must be 8080 for Lambda base images |
| `docker login` fails right after `get-login-password` | The `\|` pipe is missing | `aws ecr get-login-password ... \| docker login ...` |
| `exec format error` on Lambda | arm64 image on an x86_64 function | Set the function architecture to arm64, or build with `--platform linux/amd64` |
| `image manifest ... media type is not supported` | buildx pushed a manifest list with provenance data | Build with `--provenance=false` |
| `NO_SUCHFILE: Load model from models/... failed` | The handler's model path doesn't match the file the Dockerfile copies | Use the same file name in both |
| `Got invalid dimensions for input` | Wrong image size or channel order | Check `session.get_inputs()` and match `target_size` and the layout |
| The function still runs the old code after a push | Lambda keeps the digest it deployed | Run `aws lambda update-function-code` with the new tag |

## Lambda or SageMaker?

| | Lambda | SageMaker real-time endpoint |
|---|---|---|
| Billing | Per request and compute time; nothing when idle | Per instance-hour, 24/7 |
| Best for | Small CPU models, low or bursty traffic | Large models, GPUs, steady high traffic |
| Cold starts | Yes, a few seconds after idle | No |
| GPU | No | Yes |
| ML tooling | None | Model registry, A/B variants, monitoring |

Start with Lambda for small models. Move to SageMaker when you need a GPU, cold starts break your latency
target, traffic is steady enough to keep an instance busy, or you need its ML tooling.

## Next steps

- Put **API Gateway** in front of the function to get a public HTTP endpoint (ML Zoomcamp unit 9.7).
- Monitor invocations, errors and duration in **CloudWatch**.
- Automate image updates with **ECR lifecycle rules** and a deploy script that runs `update-function-code`.

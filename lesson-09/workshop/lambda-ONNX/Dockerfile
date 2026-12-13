FROM public.ecr.aws/lambda/python:3.13

COPY pyproject.toml uv.lock ./
# uv is mounted only for this step, and --no-cache keeps its download cache out of the image
RUN --mount=from=ghcr.io/astral-sh/uv:latest,source=/uv,target=/bin/uv \
    uv pip install --system --no-cache -r <(uv export --format requirements-txt --no-dev)

COPY lambda_function.py ./
COPY models/model.bin ./models/

CMD ["lambda_function.lambda_handler"]

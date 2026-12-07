# AWS Lambda base image for Python 3.13 (includes the Runtime Interface Emulator on port 8080)
FROM public.ecr.aws/lambda/python:3.13

# Install dependencies first so this layer is cached between code changes
COPY requirements-lambda.txt ${LAMBDA_TASK_ROOT}/
RUN pip install --no-cache-dir -r ${LAMBDA_TASK_ROOT}/requirements-lambda.txt

# The .onnx graph and its .onnx.data weights must stay side by side
COPY lambda_function.py hair_classifier_v1.onnx hair_classifier_v1.onnx.data ${LAMBDA_TASK_ROOT}/

# module.function that Lambda calls
CMD ["lambda_function.lambda_handler"]

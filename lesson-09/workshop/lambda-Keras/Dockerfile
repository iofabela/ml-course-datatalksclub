FROM public.ecr.aws/lambda/python:3.13

RUN pip install onnxruntime keras-image-helper

COPY models/clothing-model-new.onnx models/clothing-model-new.onnx
COPY lambda_function.py ./

CMD ["lambda_function.lambda_handler"]
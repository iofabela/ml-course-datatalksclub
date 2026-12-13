set -e   # stop at the first failing step, so a "done" message always means it worked
export DOCKER_CONTEXT=kiri   # every docker command below uses kiri

ECR_URL=218133495654.dkr.ecr.us-east-2.amazonaws.com
REPO_URL=${ECR_URL}/mlzoomcamp/churn-prediction-lambda
LOCAL_IMAGE=churn-prediction-lambda
REMOTE_IMAGE=${REPO_URL}:v1


echo "🔐 Logging in to ECR..."
aws ecr get-login-password --region us-east-2 \
  | docker login --username AWS --password-stdin ${ECR_URL}
echo "✅ Login done"

echo "🐳 Building ${LOCAL_IMAGE} (arm64)..."
docker build --platform linux/arm64 --provenance=false -t ${LOCAL_IMAGE} .
echo "✅ Build done"

echo "🏷️  Tagging as ${REMOTE_IMAGE}..."
docker tag ${LOCAL_IMAGE} ${REMOTE_IMAGE}
echo "✅ Tag done"

echo "🚀 Pushing to ECR..."
docker push ${REMOTE_IMAGE}
echo "✅ Push done"

echo "🎉 ALL DONE! Published ${REMOTE_IMAGE}"

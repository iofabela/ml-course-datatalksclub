import pickle
from pathlib import Path

model_path = Path(__file__).parent / 'models' / 'model.bin'

with open(model_path, 'rb') as f_in:
    pipeline = pickle.load(f_in)


def predict_single(customer):
    prob = pipeline.predict_proba([customer])[0, 1]
    return float(prob)


def lambda_handler(event, context):    
    print("Parameters:", event)
    customer = event['customer']
    prob = predict_single(customer)
    return {
        "churn_probability": prob,
        "churn": bool(prob >= 0.5)
    }
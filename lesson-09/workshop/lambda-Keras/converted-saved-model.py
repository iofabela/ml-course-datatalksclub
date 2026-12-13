from pathlib import Path

from tensorflow import keras

MODELS_DIR = Path(__file__).parent / "models"

model = keras.models.load_model(MODELS_DIR / "clothing-model-new.keras")
model.export(str(MODELS_DIR / "clothing-model-new_savedmodel"))

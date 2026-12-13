import requests

url = 'http://localhost:8080/2015-03-31/functions/function/invocations'

request = {
  "url" : 'https://raw.githubusercontent.com/alexeygrigorev/clothing-dataset-small/master/test/pants/4aabd82c-82e1-4181-a84d-d0c6e550d26d.jpg'
}

result = requests.post(url, json=request).json()
print(result)
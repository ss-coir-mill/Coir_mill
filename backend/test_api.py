import urllib.request
import urllib.parse
import mimetypes
import uuid

def post_multipart(url, filename, filepath):
    boundary = uuid.uuid4().hex
    headers = {'Content-type': f'multipart/form-data; boundary={boundary}'}
    data = []
    data.append(f'--{boundary}')
    data.append(f'Content-Disposition: form-data; name="file"; filename="{filename}"')
    data.append('Content-Type: application/octet-stream')
    data.append('')
    with open(filepath, 'rb') as f:
        file_data = f.read()
    
    body = '\r\n'.join(data).encode('utf-8') + b'\r\n' + file_data + f'\r\n--{boundary}--\r\n'.encode('utf-8')
    
    req = urllib.request.Request(url, data=body, headers=headers)
    try:
        res = urllib.request.urlopen(req)
        print("Success:", res.read().decode())
    except Exception as e:
        print("Error:", e)
        if hasattr(e, 'read'):
            print(e.read().decode())

post_multipart('http://127.0.0.1:8000/config/company/logo', 'test.jpg', 'main.py')

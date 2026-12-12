"""Loopback-only manual UI fixtures; never uploads or processes books."""
from http.server import ThreadingHTTPServer, SimpleHTTPRequestHandler
from pathlib import Path
from urllib.parse import urlsplit, unquote
import json, time
ROOT=Path(__file__).resolve().parent.parent
CATALOG=[
 {'title':'Lighthouse sample','author':'Local verification','slug':'sample','pdf':'sample/sample.pdf','audio':['sample/sample.mp3'],'words':'sample/sample.words.json'},
 {'title':'Slow sample','author':'Cancellation fixture','slug':'slow','pdf':'slow.pdf','audio':['sample/sample.mp3'],'words':'sample/sample.words.json'},
 {'title':'Missing sample','author':'Failure fixture','slug':'missing','pdf':'missing.pdf','audio':['sample/sample.mp3']},
 {'title':'Malformed transcript','author':'Validation fixture','slug':'bad','pdf':'sample/sample.pdf','audio':['sample/sample.mp3'],'words':'bad.json'},
]
class Handler(SimpleHTTPRequestHandler):
 def do_GET(self):
  path=unquote(urlsplit(self.path).path)
  fixture=path.startswith('/checks/')
  if fixture: path=path[len('/checks'):]
  if fixture and path=='/books.json':
   data=json.dumps(CATALOG).encode();self.send_response(200);self.send_header('Content-Type','application/json');self.send_header('Content-Length',str(len(data)));self.end_headers();self.wfile.write(data);return
  if fixture and path=='/bad.json':
   data=b'{"words":[{"w":"bad","s":"not a time"}]}';self.send_response(200);self.send_header('Content-Length',str(len(data)));self.end_headers();self.wfile.write(data);return
  if fixture and path=='/slow.pdf': time.sleep(6);path='/sample/sample.pdf'
  if path=='/': path='/index.html'
  if not (path in ['/index.html','/reader-core.mjs','/books.json','/books.public.json'] or path.startswith('/sample/') or path.startswith('/books/')) or '..' in path.split('/'):
   self.send_error(404);return
  self.path=path
  try: super().do_GET()
  except (BrokenPipeError,ConnectionResetError): pass
 def translate_path(self,path): return str(ROOT / path.lstrip('/'))
 def log_message(self,fmt,*args): pass
if __name__=='__main__':
 print('Calliope verification: http://127.0.0.1:8766/ (fixtures: /checks/)',flush=True)
 ThreadingHTTPServer(('127.0.0.1',8766),Handler).serve_forever()

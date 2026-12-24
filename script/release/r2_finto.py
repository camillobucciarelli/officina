"""R2 finto per i test: GET, HEAD e PUT su <cartella>/r2, con l'elenco dei PUT in <cartella>/put e la porta in
<cartella>/porta. Le richieste elencate in <cartella>/rotte ("PUT /bucket/chiave") rispondono 403.
Uso: r2_finto.py <cartella>"""
import http.server, os, socketserver, sys
radice = sys.argv[1]
class R2(http.server.BaseHTTPRequestHandler):
    def rispondi(self, stato, corpo=b""):
        self.send_response(stato)
        self.send_header("Content-Length", str(len(corpo)))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(corpo)
    def rotta(self):
        try:
            return f"{self.command} {self.path}" in open(radice + "/rotte").read().splitlines()
        except FileNotFoundError:
            return False
    def do_GET(self):
        file = radice + "/r2" + self.path
        if self.rotta():
            self.rispondi(403)
        elif os.path.isfile(file):
            self.rispondi(200, open(file, "rb").read())
        else:
            self.rispondi(404)
    do_HEAD = do_GET
    def do_PUT(self):
        corpo = self.rfile.read(int(self.headers["Content-Length"]))
        if self.rotta():
            return self.rispondi(403)
        file = radice + "/r2" + self.path
        os.makedirs(os.path.dirname(file), exist_ok=True)
        open(file, "wb").write(corpo)
        with open(radice + "/put", "a") as f:
            f.write(self.path.removeprefix("/bucket/") + "\n")
        self.rispondi(200)
# Non HTTPServer: all'avvio cerca il nome della macchina nel DNS, e sui runner macOS può metterci troppo.
server = socketserver.TCPServer(("127.0.0.1", 0), R2)
with open(radice + "/porta.tmp", "w") as f:
    f.write(str(server.server_address[1]))
os.rename(radice + "/porta.tmp", radice + "/porta")
server.serve_forever()

// A container-friendly HTTP demo. The address is explicit so the server
// listens on all interfaces, not only loopback inside the container.
use 'fun/lib/http-server.fun';

fun hello(req, res)
  res.html('<h1>Hello from Fun in Docker!</h1>');
end fun;

var s = HttpServer('0.0.0.0:8080');
s.get('/', hello);
?. 'listening on ' & s.listen();
s.run();

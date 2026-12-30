extends Node
# 每次尝试使用独立请求。只在最终结果时交还控制权，校验和安装始终由调用者完成。
signal progress(text, ratio)
signal finished(result, code, headers, body)

const MAX_ATTEMPTS = 3
const RETRY_CODES = [408, 429, 500, 502, 503, 504]
const TRANSIENT = [HTTPRequest.RESULT_TIMEOUT, HTTPRequest.RESULT_CANT_CONNECT,
	HTTPRequest.RESULT_CANT_RESOLVE, HTTPRequest.RESULT_CONNECTION_ERROR,
	HTTPRequest.RESULT_NO_RESPONSE, HTTPRequest.RESULT_CHUNKED_BODY_SIZE_MISMATCH]

var url
var headers
var limit
var title
var exact
var http
var attempt = 0
var cooldown = 0.0
var poll = 0.0

func start(address, agent, caption, size_limit, known_size):
	pause_mode = Node.PAUSE_MODE_PROCESS
	url = address
	headers = PoolStringArray([agent, "Accept-Encoding: identity"])
	title = caption
	limit = size_limit
	exact = known_size
	_send()

func _send():
	attempt += 1
	http = HTTPRequest.new()
	add_child(http)
	http.max_redirects = 0
	http.body_size_limit = limit
	http.timeout = 120
	http.connect("request_completed", self, "_done", [], CONNECT_ONESHOT)
	if http.request(url, headers, true) != OK:
		_done(HTTPRequest.RESULT_CANT_CONNECT, 0, [], PoolByteArray())
	else:
		_report()

func _process(delta):
	if cooldown > 0:
		cooldown -= delta
		if cooldown <= 0:
			_send()
	elif http != null:
		poll -= delta
		if poll <= 0:
			_report()

func _size(n):
	if n < 1024:
		return "%d B" % n
	if n < 1048576:
		return "%.1f KiB" % (n / 1024.0)
	return "%.2f MiB" % (n / 1048576.0)

func _report():
	poll = 0.15
	var received = max(0, http.get_downloaded_bytes())
	var total = limit if exact else http.get_body_size()
	var line = title
	if attempt > 1:
		line += " · 重试 %d/%d" % [attempt - 1, MAX_ATTEMPTS - 1]
	var ratio = -1.0
	if total > 0:
		ratio = clamp(float(received) / total, 0.0, 1.0)
		line += "   %d%%   %s / %s" % [int(100 * ratio), _size(received), _size(total)]
	else:
		line += "   已接收 " + _size(received)
	emit_signal("progress", line, ratio)

func _done(result, code, response_headers, body):
	http.queue_free()
	http = null
	var retry = code in RETRY_CODES or (code in [0, 200] and result in TRANSIENT)
	if retry and attempt < MAX_ATTEMPTS:
		cooldown = float(attempt)
		var reason = "HTTP %d" % code if code in RETRY_CODES else ("超时" if result == HTTPRequest.RESULT_TIMEOUT else "连接中断")
		var detail = "%s · %s，%d 秒后重试 %d/%d" % [title, reason, attempt, attempt, MAX_ATTEMPTS - 1]
		emit_signal("progress", detail, -1.0)
		return
	set_process(false)
	emit_signal("finished", result, code, response_headers, body)

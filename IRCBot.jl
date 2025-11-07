using Sockets
using MbedTLS
using HTTP

PIC_PATH   = "/srv/http/pictures"
PIC_PREFIX = "https://irc.zhaose.cyou/pictures/"

SERVER = "irc.rizon.net"
PORT   = 6697::Int
NICK   = ""
PASSWD = ""

CHANNELS = ["#zhaose-nest"]
handlers = []

try
  include("./config.jl")
catch e
  println("ERROR: LOAD CONFIG FAILED.")
end

CONF = (server=SERVER, port=PORT, nick=NICK, passwd=PASSWD, channels=CHANNELS, pic_path=PIC_PATH, pic_prefix=PIC_PREFIX)

println(CONF)

global PICS = String[]
global PICS_LOCK = ReentrantLock()

"""
Send command
"""
function irc_send(cnt, cmd)
  write(cnt, "$cmd\r\n")
end

"""
Connect to IRC server
"""
function irc_connect(server, port)
  try
    sock = connect(server, port)

    entropy = MbedTLS.Entropy()
    rng = MbedTLS.CtrDrbg()
    MbedTLS.seed!(rng, entropy)

    ctx = MbedTLS.SSLContext()
    conf = MbedTLS.SSLConfig()
    MbedTLS.config_defaults!(conf)

    MbedTLS.authmode!(conf, MbedTLS.MBEDTLS_SSL_VERIFY_REQUIRED)
    MbedTLS.rng!(conf, rng)

    MbedTLS.ca_chain!(conf)
    MbedTLS.hostname!(ctx, server)

    MbedTLS.setup!(ctx, conf)
    MbedTLS.set_bio!(ctx, sock)

    MbedTLS.handshake!(ctx)

    return ctx
  catch e
    println("ERROR: CONNECT FAIL: $e")
    return nothing
  end
end

"""
Login and join channel
"""
function init_irc(cnt, conf)
  nick = conf.nick
  irc_send(cnt, "NICK $nick")
  irc_send(cnt, "USER $nick 0 * :Zhaose Bot")
  # irc_send(cnt, "MSG NickServ IDENTIFY $passwd")
end

"""
Process line
"""
function handler(cnt, conf, line)
  try
    parts = split(strip(line)," "; limit=4)
    prefix  = ""
    command = ""
    parameters = String[]

    if parts[1][1] == ':'
      prefix = popfirst!(parts)
    end

    command = popfirst!(parts)
    parameters = parts

    println((prefix, command, parameters))

    if command == "PING"
      pong(cnt, conf, (prefix, command, parameters))
    elseif command == "001"
      server_init(cnt, conf, ())
    end
    
    for f in handlers
      try
        f(cnt, conf, (prefix, command, parameters))
      catch e
        println("ERROR: HANDLER FAILED: $e")
      end
    end

  catch e
    println("ERROR: LINE PROCESS FAIL: $e")
  end
end

"""
Ping Pong
"""
function pong(cnt, _, (_, cmd, par))
  pong_context = par[1]
  irc_send(cnt, "PONG $pong_context")
  println("INFO: PONG to server")
end

"""
Join events
"""
function server_init(cnt, conf, _)
  passwd = conf.passwd
  if passwd != nothing
    irc_send(cnt, "PRIVMSG NickServ :IDENTIFY $passwd")
  end
  for chnl in conf.channels
    irc_send(cnt, "JOIN $chnl")
  end
end

"""
Picture Reply
"""
function give_picture(cnt, conf, (pre, cmd, par))
  PIC_CMD = "PICTURE"
  if cmd == "PRIVMSG"
    if par[1][1] == '#'
      sender = par[1]
    else
      sender = split(pre, "!")[1][2:end]
    end
    msg = par[2][2:end]
    parts = split(strip(msg), " ")
    if uppercase(parts[1]) == PIC_CMD
      pic_files = readdir(conf.pic_path) 
      url = conf.pic_prefix * HTTP.escape(rand(pic_files))
      irc_send(cnt, "PRIVMSG $sender :ENJOY YOUR PICTURE:")
      irc_send(cnt, "PRIVMSG $sender :$url")
    end
  end
end

"""
Main loop
"""
function main_loop(cnt, conf, cb)

  pipe = Pipe()
  Base.link_pipe!(pipe)
  pt = Threads.@spawn begin
    while !eof(pipe)
      try
        line = readline(pipe)
        cb(cnt, conf, line)
      catch e
        println("ERROR: READ PIPE FAIL: $e")
      end
    end
  end

  while !eof(cnt)
    data = String(readavailable(cnt))
    if isempty(data)
      sleep(0.05)
      continue
    end
    write(pipe, data)
  end

  close(pipe)
  wait(pt)
end

function main()
  cnt = irc_connect(SERVER, PORT)
  init_irc(cnt, CONF)
  main_loop(cnt, CONF, handler)
end

handlers = [give_picture]

main()
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:chatting_app_socket/models/message.dart';
import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:intl/intl.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

class ChatScreen extends StatefulWidget {
  final String myId;
  final String targetId;
  const ChatScreen({super.key, required this.myId, required this.targetId});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final TextEditingController _textFieldController = TextEditingController();
  final List<ChatMessage> messages = [];
  late WebSocketChannel channel;
  late String myUserId;
  late String targetUserId;
  final DateFormat messageTimeFormat = DateFormat('yyyy-M-d | h:mm a');
  bool isTyping = false;
  bool isOnline = false;
  bool isAudioCall = false;
  DateTime? lastSeen;
  RTCPeerConnection? _peerConnection;
  MediaStream? _localStream;
  RTCVideoRenderer? _localRenderer;
  RTCVideoRenderer? _remoteRenderer;
  final FocusNode _messageFocusNode = FocusNode();
  bool _inCall = false;
  List<Map<String, dynamic>> fsDataList = [];

  String getChatId(String a, String b) {
    return a.compareTo(b) < 0 ? '${a}_$b' : '${b}_$a';
  }

  //to load Gif and stickers
  void _onContentInserted(KeyboardInsertedContent content) async {
    Uint8List? bytes = content.data;

    // If bytes are not directly provided, load them from URI
    if (bytes == null) {
      final file = File.fromUri(Uri.parse(content.uri));
      bytes = await file.readAsBytes();
    }

    setState(() {
      messages.insert(
        0,
        ChatMessage(
          from: myUserId,
          text: '',
          imageBytes: bytes,
          time: DateTime.now(),
        ),
      );
    });

    // OPTIONAL: send to server as base64
    channel.sink.add(
      jsonEncode({
        "type": "image",
        "to": targetUserId,
        "image": base64Encode(bytes),
      }),
    );
  }

  final Map<String, dynamic> rtcConfig = {
    'iceServers': [
      {'urls': 'stun:stun.l.google.com:19302'},
    ],
  };

  Future<void> _initRenderers() async {
    if (_localRenderer != null && _remoteRenderer != null) return;

    _localRenderer = RTCVideoRenderer();
    _remoteRenderer = RTCVideoRenderer();

    await _localRenderer!.initialize();
    await _remoteRenderer!.initialize();
  }

  Future<void> startCall({required bool audioOnly}) async {
    isAudioCall = audioOnly;
    // _messageFocusNode.unfocus();
    // FocusManager.instance.primaryFocus?.unfocus();
    await _initRenderers();

    _localStream = await navigator.mediaDevices.getUserMedia({
      'audio': true,
      // 'video': !audioOnly,
      'video': audioOnly ? false : {'facingMode': 'user'},
    });

    _localRenderer!.srcObject = _localStream;

    _peerConnection = await createPeerConnection(rtcConfig);

    _localStream!.getTracks().forEach((track) {
      _peerConnection!.addTrack(track, _localStream!);
    });

    _peerConnection!.onTrack = (event) {
      setState(() {
        _remoteRenderer!.srcObject = event.streams[0];
        _inCall = true;
      });
    };

    _peerConnection!.onIceCandidate = (candidate) {
      channel.sink.add(
        jsonEncode({
          'type': 'ice-candidate',
          'to': targetUserId,
          'candidate': candidate.toMap(),
        }),
      );
    };

    final offer = await _peerConnection!.createOffer();
    await _peerConnection!.setLocalDescription(offer);

    channel.sink.add(
      jsonEncode({
        'type': 'call-offer',
        'to': targetUserId,
        'isAudioCall': audioOnly,
        'sdp': offer.toMap(),
      }),
    );

    setState(() => _inCall = true);
  }

  MediaStreamTrack? _getAudioTrack() {
    return _localStream?.getAudioTracks().isNotEmpty == true
        ? _localStream!.getAudioTracks().first
        : null;
  }

  Future<void> endCall() async {
    final audioTrack = _getAudioTrack();

    if (_localStream != null) {
      for (final track in _localStream!.getTracks()) {
        track.stop();
      }
    }

    if (audioTrack != null) {
      await Helper.setMicrophoneMute(false, audioTrack);
    }

    await Helper.setSpeakerphoneOn(false);

    await _peerConnection?.close();
    _peerConnection = null;

    await _localStream?.dispose();
    _localStream = null;

    _localRenderer?.srcObject = null;
    _remoteRenderer?.srcObject = null;

    if (audioTrack != null) {
      await Helper.setMicrophoneMute(false, audioTrack);
    }

    setState(() {
      _inCall = false;
      isAudioCall = false;
    });

    channel.sink.add(jsonEncode({'type': 'call-end', 'to': targetUserId}));
  }

  Future<void> _handleRemoteEndCall() async {
    final audioTrack = _getAudioTrack();

    if (_localStream != null) {
      for (final track in _localStream!.getTracks()) {
        track.stop();
      }
    }

    if (audioTrack != null) {
      await Helper.setMicrophoneMute(false, audioTrack);
    }

    await Helper.setSpeakerphoneOn(false);

    _peerConnection?.close();
    _peerConnection = null;

    _localStream?.dispose();
    _localStream = null;

    _localRenderer?.srcObject = null;
    _remoteRenderer?.srcObject = null;

    setState(() {
      _inCall = false;
      isAudioCall = false;
    });
  }

  Future<void> _sendMessage() async {
    final text = _textFieldController.text.trim();
    if (text.isEmpty) return;

    channel.sink.add(
      jsonEncode({"type": "message", "to": targetUserId, "text": text}),
    );
    setState(() {
      messages.insert(
        0,
        ChatMessage(from: myUserId, text: text, time: DateTime.now()),
      );
    });
    _sendTyping(false);
    _textFieldController.clear();
  }

  void _sendTyping(bool isTyping) {
    channel.sink.add(
      jsonEncode({"type": "typing", "to": targetUserId, "isTyping": isTyping}),
    );
  }

  // //for broadcasting like group chat with local server
  // @override
  // void initState() {
  //   super.initState();

  //   channel = WebSocketChannel.connect(
  //     Platform.isAndroid
  // ? Uri.parse('ws://10.0.2.2:8080')
  // : Uri.parse('ws://127.0.0.1:8080'),
  //     protocols: {},
  //   );

  //   channel.stream.listen((message) {
  //     setState(() {
  //       messages.insert(0, message);
  //     });
  //   });
  // }

  // for specific user chatting with local server
  // @override
  // void initState() {
  //   super.initState();
  //   targetUserId = widget.targetId;
  //   myUserId = widget.myId;
  //   channel = WebSocketChannel.connect(
  //     Platform.isAndroid
  //         ? Uri.parse('ws://10.0.2.2:8080')
  //         : Uri.parse('ws://127.0.0.1:8080'),
  //   );

  //   // Send identity to server
  //   channel.sink.add(jsonEncode({"type": "register", "userId": myUserId}));
  //   channel.stream.listen((message) async {
  //     final data = jsonDecode(message);
  //     if (data["type"] == "message" && data["from"] == targetUserId) {
  //       setState(() {
  //         messages.insert(
  //           0,
  //           ChatMessage(
  //             from: data["from"],
  //             text: data["text"],
  //             time: DateTime.fromMillisecondsSinceEpoch(data["timestamp"]),
  //           ),
  //         );
  //       });
  //     }

  //     if (data["type"] == "typing" && data["from"] == targetUserId) {
  //       setState(() {
  //         isTyping = data["isTyping"];
  //       });
  //     }

  //     if (data["type"] == "status") {
  //       setState(() {
  //         isOnline = data["online"];
  //         if (data["lastSeen"] != null) {
  //           lastSeen = DateTime.fromMillisecondsSinceEpoch(data["lastSeen"]);
  //         }
  //       });
  //     }

  //     if (data["type"] == "image" && data["from"] == targetUserId) {
  //       setState(() {
  //         messages.insert(
  //           0,
  //           ChatMessage(
  //             from: data["from"],
  //             text: '',
  //             imageBytes: base64Decode(data["image"]),
  //             time: DateTime.fromMillisecondsSinceEpoch(data["timestamp"]),
  //           ),
  //         );
  //       });
  //     }
  //     if (data['type'] == 'call-offer' && data["from"] == targetUserId) {
  //       isAudioCall = data['isAudioCall'] ?? false;
  //       // _messageFocusNode.unfocus();
  //       // FocusManager.instance.primaryFocus?.unfocus();
  //       await _initRenderers();

  //       _peerConnection = await createPeerConnection(rtcConfig);

  //       _localStream = await navigator.mediaDevices.getUserMedia({
  //         'audio': true,
  //         // 'video': isAudioCall ? false : true,
  //         'video': !isAudioCall,
  //       });

  //       _localRenderer!.srcObject = _localStream;

  //       _localStream!.getTracks().forEach((track) {
  //         _peerConnection!.addTrack(track, _localStream!);
  //       });

  //       _peerConnection!.onTrack = (event) {
  //         setState(() {
  //           _remoteRenderer!.srcObject = event.streams[0];
  //           _inCall = true;
  //         });
  //       };

  //       _peerConnection!.onIceCandidate = (candidate) {
  //         channel.sink.add(
  //           jsonEncode({
  //             'type': 'ice-candidate',
  //             'to': data['from'],
  //             'candidate': candidate.toMap(),
  //           }),
  //         );
  //       };

  //       await _peerConnection!.setRemoteDescription(
  //         RTCSessionDescription(data['sdp']['sdp'], data['sdp']['type']),
  //       );

  //       final answer = await _peerConnection!.createAnswer();
  //       await _peerConnection!.setLocalDescription(answer);

  //       channel.sink.add(
  //         jsonEncode({
  //           'type': 'call-answer',
  //           'to': data['from'],
  //           'sdp': answer.toMap(),
  //         }),
  //       );
  //     }

  //     if (data['type'] == 'call-answer' && data["from"] == targetUserId) {
  //       await _peerConnection?.setRemoteDescription(
  //         RTCSessionDescription(data['sdp']['sdp'], data['sdp']['type']),
  //       );
  //     }

  //     if (data['type'] == 'ice-candidate' && data["from"] == targetUserId) {
  //       await _peerConnection?.addCandidate(
  //         RTCIceCandidate(
  //           data['candidate']['candidate'],
  //           data['candidate']['sdpMid'],
  //           data['candidate']['sdpMLineIndex'],
  //         ),
  //       );
  //     }

  //     if (data['type'] == 'call-end' && data['from'] == targetUserId) {
  //       _handleRemoteEndCall();
  //     }
  //   });
  // }

  // // with railway server
  @override
  void initState() {
    super.initState();
    targetUserId = widget.targetId;
    myUserId = widget.myId;

    channel = WebSocketChannel.connect(
      Uri.parse('wss://chat-server-production-32d9.up.railway.app'),
    );

    // Send identity to server
    channel.sink.add(jsonEncode({"type": "register", "userId": myUserId}));

    channel.stream.listen((message) async {
      final data = jsonDecode(message);
      if (data["type"] == "message" && data["from"] == targetUserId) {
        setState(() {
          messages.insert(
            0,
            ChatMessage(
              from: data["from"],
              text: data["text"],
              time: DateTime.fromMillisecondsSinceEpoch(data["timestamp"]),
            ),
          );
        });
      }

      if (data["type"] == "typing" && data["from"] == targetUserId) {
        setState(() {
          isTyping = data["isTyping"];
        });
      }

      if (data["type"] == "status") {
        setState(() {
          isOnline = data["online"];
          if (data["lastSeen"] != null) {
            lastSeen = DateTime.fromMillisecondsSinceEpoch(data["lastSeen"]);
          }
        });
      }

      if (data["type"] == "image" && data["from"] == targetUserId) {
        setState(() {
          messages.insert(
            0,
            ChatMessage(
              from: data["from"],
              text: '',
              imageBytes: base64Decode(data["image"]),
              time: DateTime.fromMillisecondsSinceEpoch(data["timestamp"]),
            ),
          );
        });
      }
      if (data['type'] == 'call-offer' && data["from"] == targetUserId) {
        isAudioCall = data['isAudioCall'] ?? false;
        // _messageFocusNode.unfocus();
        // FocusManager.instance.primaryFocus?.unfocus();
        await _initRenderers();

        _peerConnection = await createPeerConnection(rtcConfig);

        _localStream = await navigator.mediaDevices.getUserMedia({
          'audio': true,
          // 'video': isAudioCall ? false : true,
          'video': !isAudioCall,
        });

        _localRenderer!.srcObject = _localStream;

        _localStream!.getTracks().forEach((track) {
          _peerConnection!.addTrack(track, _localStream!);
        });

        _peerConnection!.onTrack = (event) {
          setState(() {
            _remoteRenderer!.srcObject = event.streams[0];
            _inCall = true;
          });
        };

        _peerConnection!.onIceCandidate = (candidate) {
          channel.sink.add(
            jsonEncode({
              'type': 'ice-candidate',
              'to': data['from'],
              'candidate': candidate.toMap(),
            }),
          );
        };

        await _peerConnection!.setRemoteDescription(
          RTCSessionDescription(data['sdp']['sdp'], data['sdp']['type']),
        );

        final answer = await _peerConnection!.createAnswer();
        await _peerConnection!.setLocalDescription(answer);

        channel.sink.add(
          jsonEncode({
            'type': 'call-answer',
            'to': data['from'],
            'sdp': answer.toMap(),
          }),
        );
      }

      if (data['type'] == 'call-answer' && data["from"] == targetUserId) {
        await _peerConnection?.setRemoteDescription(
          RTCSessionDescription(data['sdp']['sdp'], data['sdp']['type']),
        );
      }

      if (data['type'] == 'ice-candidate' && data["from"] == targetUserId) {
        await _peerConnection?.addCandidate(
          RTCIceCandidate(
            data['candidate']['candidate'],
            data['candidate']['sdpMid'],
            data['candidate']['sdpMLineIndex'],
          ),
        );
      }

      if (data['type'] == 'call-end' && data['from'] == targetUserId) {
        _handleRemoteEndCall();
      }
    });
  }

  // broadcasting sending messages
  // void _sendMessage() {
  //   final text = _textFieldController.text.trim();

  //   if (text.isNotEmpty) {
  //     channel.sink.add(text);
  //     _textFieldController.clear();
  //     setState(() {});
  //   }
  // }

  @override
  void dispose() {
    _sendTyping(false);
    _localRenderer?.dispose();
    _remoteRenderer?.dispose();

    _localStream?.dispose();
    _peerConnection?.close();
    channel.sink.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _inCall ? false : true,
      child: Scaffold(
        appBar: _inCall
            ? null
            : AppBar(
                toolbarHeight: 65,
                backgroundColor: Colors.amber.withValues(alpha: 0.4),
                title: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Stack(
                              children: [
                                Container(
                                  alignment: Alignment.center,
                                  width: 45,
                                  height: 45,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: Colors.blueGrey,
                                  ),
                                  child: Text(
                                    targetUserId.trim()[0].toUpperCase(),
                                    style: TextStyle(
                                      fontSize: 20,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                                Positioned(
                                  right: 0,
                                  bottom: 1,
                                  child: Container(
                                    width: 15,
                                    height: 15,
                                    decoration: BoxDecoration(
                                      color: isOnline
                                          ? Colors.green
                                          : Colors.grey,
                                      borderRadius: BorderRadius.all(
                                        Radius.circular(100),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            Padding(
                              padding: const EdgeInsets.only(left: 8.0),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    targetUserId,
                                    style: TextStyle(fontSize: 15),
                                  ),
                                  Text(
                                    isOnline
                                        ? "Online"
                                        : (lastSeen != null
                                              ? "Last seen ${DateFormat('hh:mm a').format(lastSeen!)}"
                                              : "Offline"),

                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: Colors.grey,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                    // GestureDetector(
                    //   onTap: () {
                    //     !_inCall
                    //         ? isOnline
                    //             ? {
                    //               setState(() {
                    //                 isAudioCall = true;
                    //                 // startCall(false);
                    //                 startCall(audioOnly: true);
                    //               }),
                    //               // startCall(false);
                    //               // print('isAudioCall is $isAudioCall');
                    //             }
                    //             : ScaffoldMessenger.of(context).showSnackBar(
                    //               SnackBar(
                    //                 duration: Duration(milliseconds: 300),
                    //                 backgroundColor: Colors.red,
                    //                 content: Text(
                    //                   'Receiver is not online',
                    //                   style: TextStyle(
                    //                     fontSize: 15,
                    //                     fontWeight: FontWeight.bold,
                    //                   ),
                    //                 ),
                    //               ),
                    //             )
                    //         : null;
                    //   },
                    //   child: Icon(Icons.phone),
                    // ),
                    IconButton(
                      icon: const Icon(Icons.phone),
                      onPressed: isOnline && !_inCall
                          ? () => startCall(audioOnly: true)
                          : null,
                    ),
                    // GestureDetector(
                    //   onTap: () {
                    //     !_inCall
                    //         ? isOnline
                    //             ? {
                    //               setState(() {
                    //                 isAudioCall = false;
                    //                 // startCall(true);
                    //                 startCall(audioOnly: false);
                    //               }),
                    //               // startCall(false);
                    //               // print('isAudioCall is $isAudioCall');
                    //             }
                    //             : ScaffoldMessenger.of(context).showSnackBar(
                    //               SnackBar(
                    //                 duration: Duration(milliseconds: 300),
                    //                 backgroundColor: Colors.red,
                    //                 content: Text(
                    //                   'Receiver is not online',
                    //                   style: TextStyle(
                    //                     fontSize: 15,
                    //                     fontWeight: FontWeight.bold,
                    //                   ),
                    //                 ),
                    //               ),
                    //             )
                    //         : null;
                    //   },
                    //   child: Icon(Icons.videocam),
                    // ),
                    IconButton(
                      icon: const Icon(Icons.videocam),
                      onPressed: isOnline && !_inCall
                          ? () => startCall(audioOnly: false)
                          : null,
                    ),
                  ],
                ),
              ),
        body: Container(
          decoration: BoxDecoration(
            image: DecorationImage(
              image: NetworkImage(
                'https://images.unsplash.com/photo-1506744038136-46273834b3fb?ixlib=rb-4.0.3&ixid=M3wxMjA3fDB8MHxzZWFyY2h8Mnx8c2xpdmVyJTIwYXBwfGVufDB8fDB8fHww&w=1000&q=80',
              ),
              fit: BoxFit.cover,
            ),
          ),
          child: Stack(
            children: [
              Column(
                children: [
                  Expanded(
                    child: ListView.builder(
                      reverse: true,
                      itemCount: messages.length,
                      itemBuilder: (context, index) {
                        final message = messages[index];
                        final isMe = message.from == myUserId;

                        return Dismissible(
                          key: UniqueKey(),
                          onDismissed: (DismissDirection dir) {
                            setState(() => messages.removeAt(index));
                            ScaffoldMessenger.of(context).hideCurrentSnackBar();
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                showCloseIcon: true,
                                duration: const Duration(seconds: 2),
                                content: Text(
                                  dir == DismissDirection.startToEnd
                                      ? 'Message deleted'
                                      : 'Message archived',
                                ),
                                action: SnackBarAction(
                                  label: 'UNDO',
                                  onPressed: () {
                                    setState(() {
                                      messages.insert(index, message);
                                    });
                                  },
                                ),
                              ),
                            );
                          },
                          background: Container(
                            color: Colors.red,
                            alignment: Alignment.centerLeft,
                            child: Icon(Icons.delete),
                          ),
                          secondaryBackground: Container(
                            color: Colors.green,
                            alignment: Alignment.centerRight,
                            child: Icon(Icons.archive),
                          ),
                          child: Column(
                            children: [
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8.0,
                                ),
                                child: Align(
                                  alignment: isMe
                                      ? Alignment.centerRight
                                      : Alignment.centerLeft,
                                  child: SelectableText(
                                    messageTimeFormat.format(
                                      messages[index].time,
                                    ),
                                  ),
                                ),
                              ),
                              Padding(
                                padding: const EdgeInsets.only(
                                  bottom: 16.0,
                                  left: 8.0,
                                  right: 8.0,
                                ),
                                child: Align(
                                  alignment: isMe
                                      ? Alignment.centerRight
                                      : Alignment.centerLeft,
                                  child: Row(
                                    mainAxisAlignment: isMe
                                        ? MainAxisAlignment.end
                                        : MainAxisAlignment.start,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.center,
                                    children: [
                                      if (!isMe)
                                        Container(
                                          width: 45,
                                          height: 45,
                                          alignment: Alignment.center,
                                          decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            color: Colors.blueGrey,
                                          ),
                                          child: Text(
                                            targetUserId
                                                .trim()[0]
                                                .toUpperCase(),
                                            style: TextStyle(
                                              fontSize: 20,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                        ),
                                      const SizedBox(width: 8),
                                      Flexible(
                                        child: Container(
                                          padding: EdgeInsets.all(10),
                                          decoration: BoxDecoration(
                                            color: isMe
                                                ? message.isImage
                                                      ? Colors.transparent
                                                      : Colors
                                                            .deepPurple
                                                            .shade100
                                                : Colors.black12,
                                            borderRadius: BorderRadius.circular(
                                              18,
                                            ),
                                          ),
                                          child: message.isImage
                                              ? ClipRRect(
                                                  child: Image.memory(
                                                    message.imageBytes!,
                                                    width: 150,
                                                    fit: BoxFit.cover,
                                                  ),
                                                )
                                              : Text(
                                                  messages[index].text,
                                                  style: TextStyle(
                                                    fontSize: 15,
                                                  ),
                                                  softWrap: true,
                                                ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                    // child: StreamBuilder<QuerySnapshot>(
                    //   stream:
                    //       db
                    //           .collection('chats')
                    //           .doc(getChatId(myUserId, targetUserId))
                    //           .collection('messages')
                    //           .orderBy('timestamp', descending: true)
                    //           .snapshots(),
                    //   builder: (context, snapshot) {
                    //     if (!snapshot.hasData) {
                    //       return Center(child: CircularProgressIndicator());
                    //     }

                    //     final docs = snapshot.data!.docs;

                    //     return ListView.builder(
                    //       reverse: true,
                    //       itemCount: docs.length,
                    //       itemBuilder: (context, index) {
                    //         final data =
                    //             docs[index].data() as Map<String, dynamic>;
                    //         final isMe = data['from'] == myUserId;

                    //         // Safe avatar initial
                    //         final avatarInitial =
                    //             (targetUserId.isNotEmpty)
                    //                 ? targetUserId.trim()[0].toUpperCase()
                    //                 : '?';

                    //         // Timestamp
                    //         final timestamp =
                    //             data['timestamp'] != null
                    //                 ? (data['timestamp'] as Timestamp).toDate()
                    //                 : DateTime.now();

                    //         final isImage = data['type'] == 'image';
                    //         final imageBytes =
                    //             isImage ? base64Decode(data['image']) : null;
                    //         final text = isImage ? '' : data['text'] ?? '';

                    //         return Dismissible(
                    //           key: UniqueKey(),
                    //           background: Container(
                    //             color: Colors.red,
                    //             alignment: Alignment.centerLeft,
                    //             child: Icon(Icons.delete),
                    //           ),
                    //           secondaryBackground: Container(
                    //             color: Colors.green,
                    //             alignment: Alignment.centerRight,
                    //             child: Icon(Icons.archive),
                    //           ),
                    //           onDismissed: (dir) {
                    //             db
                    //                 .collection('chats')
                    //                 .doc(getChatId(myUserId, targetUserId))
                    //                 .collection('messages')
                    //                 .doc(docs[index].id)
                    //                 .delete();
                    //             ScaffoldMessenger.of(context).showSnackBar(
                    //               SnackBar(
                    //                 duration: Duration(seconds: 2),
                    //                 content: Text(
                    //                   dir == DismissDirection.startToEnd
                    //                       ? 'Message deleted'
                    //                       : 'Message archived',
                    //                 ),
                    //               ),
                    //             );
                    //           },
                    //           child: Column(
                    //             crossAxisAlignment:
                    //                 isMe
                    //                     ? CrossAxisAlignment.end
                    //                     : CrossAxisAlignment.start,
                    //             children: [
                    //               Padding(
                    //                 padding: const EdgeInsets.symmetric(
                    //                   horizontal: 8.0,
                    //                 ),
                    //                 child: Align(
                    //                   alignment:
                    //                       isMe
                    //                           ? Alignment.centerRight
                    //                           : Alignment.centerLeft,
                    //                   child: SelectableText(
                    //                     DateFormat(
                    //                       'yyyy-M-d | h:mm a',
                    //                     ).format(timestamp),
                    //                     style: TextStyle(
                    //                       fontSize: 12,
                    //                       color: Colors.grey,
                    //                     ),
                    //                   ),
                    //                 ),
                    //               ),
                    //               Padding(
                    //                 padding: const EdgeInsets.only(
                    //                   bottom: 16.0,
                    //                   left: 8.0,
                    //                   right: 8.0,
                    //                 ),
                    //                 child: Row(
                    //                   mainAxisAlignment:
                    //                       isMe
                    //                           ? MainAxisAlignment.end
                    //                           : MainAxisAlignment.start,
                    //                   crossAxisAlignment:
                    //                       CrossAxisAlignment.center,
                    //                   children: [
                    //                     if (!isMe)
                    //                       Container(
                    //                         width: 45,
                    //                         height: 45,
                    //                         alignment: Alignment.center,
                    //                         decoration: BoxDecoration(
                    //                           shape: BoxShape.circle,
                    //                           color: Colors.blueGrey,
                    //                         ),
                    //                         child: Text(
                    //                           avatarInitial,
                    //                           style: TextStyle(
                    //                             fontSize: 20,
                    //                             fontWeight: FontWeight.bold,
                    //                           ),
                    //                         ),
                    //                       ),
                    //                     if (!isMe) const SizedBox(width: 8),
                    //                     Flexible(
                    //                       child: Container(
                    //                         padding: EdgeInsets.all(10),
                    //                         decoration: BoxDecoration(
                    //                           color:
                    //                               isMe
                    //                                   ? isImage
                    //                                       ? Colors.transparent
                    //                                       : Colors
                    //                                           .deepPurple
                    //                                           .shade100
                    //                                   : Colors.black12,
                    //                           borderRadius: BorderRadius.circular(
                    //                             18,
                    //                           ),
                    //                         ),
                    //                         child:
                    //                             isImage
                    //                                 ? ClipRRect(
                    //                                   child: Image.memory(
                    //                                     imageBytes!,
                    //                                     width: 150,
                    //                                     fit: BoxFit.cover,
                    //                                   ),
                    //                                 )
                    //                                 : Text(
                    //                                   text,
                    //                                   style: TextStyle(
                    //                                     fontSize: 15,
                    //                                   ),
                    //                                 ),
                    //                       ),
                    //                     ),
                    //                   ],
                    //                 ),
                    //               ),
                    //             ],
                    //           ),
                    //         );
                    //       },
                    //     );
                    //   },
                    // ),
                  ),
                  Row(
                    children: [
                      isTyping && !_inCall
                          ? Padding(
                              padding: const EdgeInsets.all(8.0),
                              child: Text(
                                'Typing...',
                                style: TextStyle(
                                  fontSize: 13,
                                  color: Colors.grey,
                                  fontStyle: FontStyle.italic,
                                ),
                              ),
                            )
                          : const SizedBox(),
                    ],
                  ),
                  !_inCall
                      ? Padding(
                          padding: const EdgeInsets.all(8.0),
                          child: Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  focusNode: _messageFocusNode,
                                  style: TextStyle(color: Colors.white),

                                  contentInsertionConfiguration:
                                      ContentInsertionConfiguration(
                                        allowedMimeTypes: const <String>[
                                          'image/png',
                                          'image/gif',
                                          'image/jpeg',
                                          'image/webp',
                                        ],
                                        onContentInserted: _onContentInserted,
                                      ),
                                  controller: _textFieldController,
                                  decoration: InputDecoration(
                                    hintText: 'Type a message...',
                                    hintStyle: TextStyle(color: Colors.white54),
                                    enabledBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(10.0),
                                      borderSide: BorderSide(
                                        width: 1.0,
                                        color: Colors.amber,
                                      ),
                                    ),
                                    focusedBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(10.0),
                                      borderSide: BorderSide(
                                        width: 1.0,
                                        color: Colors.amber,
                                      ),
                                    ),
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(15),
                                    ),
                                  ),
                                  onChanged: (value) => {
                                    setState(() {
                                      _sendTyping(value.isNotEmpty);
                                    }),
                                  },
                                ),
                              ),
                              IconButton(
                                padding: EdgeInsets.only(left: 8),
                                icon: Icon(
                                  Icons.send,
                                  color:
                                      _textFieldController.text.trim().isEmpty
                                      ? Colors.white
                                      : Colors.amber,
                                ),
                                onPressed:
                                    _textFieldController.text.trim().isEmpty
                                    ? null
                                    : _sendMessage,
                              ),
                            ],
                          ),
                        )
                      : const SizedBox(),
                ],
              ),
              // Column(
              //     children:
              //         fsDataList.map((data) {
              //           return Card(
              //             child: ListTile(
              //               title: Text(
              //                 '${data['first_name']} ${data['last_name']}',
              //               ),
              //               subtitle: Text('Age: ${data['age']}'),
              //             ),
              //           );
              //         }).toList(),
              //   ),
              if (_inCall)
                Positioned.fill(
                  child: isAudioCall
                      ? Stack(
                          children: [
                            Container(
                              width: MediaQuery.sizeOf(context).width,
                              height: MediaQuery.sizeOf(context).height,
                              decoration: BoxDecoration(color: Colors.black),
                              child: Container(
                                width: MediaQuery.sizeOf(context).width,
                                height: MediaQuery.sizeOf(context).height,
                                decoration: BoxDecoration(
                                  color: Colors.blueGrey,
                                  shape: BoxShape.circle,
                                ),
                                // child: Text(
                                //   textAlign: TextAlign.center,
                                //   targetUserId.trim()[0].toUpperCase(),
                                //   style: TextStyle(
                                //     fontSize: 20,
                                //     fontWeight: FontWeight.bold,
                                //   ),
                                // ),
                              ),
                            ),
                            Positioned(
                              bottom: 250,
                              left: 0,
                              right: 0,
                              child: Text(
                                textAlign: TextAlign.center,
                                targetUserId.trim()[0].toUpperCase(),
                                style: TextStyle(
                                  fontSize: 200,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                            Positioned(
                              bottom: 30,
                              left: 0,
                              right: 0,
                              child: Center(
                                child: FloatingActionButton(
                                  backgroundColor: Colors.red,
                                  onPressed: endCall,
                                  child: Icon(Icons.call_end),
                                ),
                              ),
                            ),
                          ],
                        )
                      : Container(
                          width: 200,
                          height: MediaQuery.sizeOf(context).height,
                          color: Colors.black,
                          child: Stack(
                            children: [
                              RTCVideoView(
                                _remoteRenderer!,
                                objectFit: RTCVideoViewObjectFit
                                    .RTCVideoViewObjectFitCover,
                              ),
                              Positioned(
                                right: 16,
                                top: 16,
                                width: 120,
                                height: 160,
                                child: RTCVideoView(
                                  _localRenderer!,
                                  mirror: true,
                                ),
                              ),
                              Positioned(
                                bottom: 30,
                                left: 0,
                                right: 0,
                                child: Center(
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.center,
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      FloatingActionButton(
                                        backgroundColor: Colors.red,
                                        onPressed: endCall,
                                        child: Icon(Icons.call_end),
                                      ),
                                      const SizedBox(width: 20),
                                      FloatingActionButton(
                                        backgroundColor: Colors.grey,
                                        onPressed: () {
                                          if (_localStream == null) return;
                                          final videoTrack = _localStream!
                                              .getVideoTracks()
                                              .first;
                                          Helper.switchCamera(videoTrack);
                                        },
                                        child: Icon(Icons.cameraswitch),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:agora_rtc_engine/agora_rtc_engine.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:wepree_beta_3/services/callservice.dart';


class CallScreen extends StatefulWidget {
  final String callId;
  final String name;
  final String photo;
  final bool isVideo;
  final bool isIncoming;

  const CallScreen({
    super.key,
    required this.callId,
    required this.name,
    required this.photo,
    this.isVideo = false,
    this.isIncoming = false,
  });

  @override
  State<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends State<CallScreen> {
  final _callService = CallService();
  late RtcEngine _engine;
  bool _localUserJoined = false;
  int? _remoteUid;
  bool isMuted = false;
  bool isSpeakerOn = true;
  StreamSubscription? _callSubscription;

  @override
  void initState() {
    super.initState();
    _initAgora();
    _listenToCallStatus();
  }

  void _listenToCallStatus() {
    _callSubscription = _callService.callStream(widget.callId).listen((snap) {
      if (snap.exists) {
        final status = snap.get('status');
        if (status == 'ended' || status == 'declined') {
          _leaveChannel();
        }
      } else {
        _leaveChannel();
      }
    });
  }

  Future<void> _initAgora() async {
    // Request permissions
    await [Permission.microphone, Permission.camera].request();

    final appId = dotenv.env['AGORA_APP_ID'] ?? "ff679e60f8a44f96b15e70fe9cddffbd";
    if (appId == "ff679e60f8a44f96b15e70fe9cddffbd" || appId.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text("Error: Agora App ID is not configured. Please check your .env file."),
            backgroundColor: Colors.red,
            duration: Duration(seconds: 5),
          ),
        );
      }
      return;
    }

    _engine = createAgoraRtcEngine();
    await _engine.initialize(RtcEngineContext(
      appId: appId,
      channelProfile: ChannelProfileType.channelProfileCommunication,
    ));

    _engine.registerEventHandler(
      RtcEngineEventHandler(
        onJoinChannelSuccess: (RtcConnection connection, int elapsed) {
          setState(() => _localUserJoined = true);
        },
        onUserJoined: (RtcConnection connection, int remoteUid, int elapsed) {
          setState(() => _remoteUid = remoteUid);
        },
        onUserOffline: (RtcConnection connection, int remoteUid, UserOfflineReasonType reason) {
          setState(() => _remoteUid = null);
          _endCall();
        },
      ),
    );

    if (widget.isVideo) {
      await _engine.enableVideo();
      await _engine.startPreview();
    }

    // Join channel
    await _engine.joinChannel(
      token: '', // Use a token server for production
      channelId: widget.callId,
      uid: 0,
      options: const ChannelMediaOptions(),
    );
  }

  void _endCall() async {
    await _callService.endCall(widget.callId);
    _leaveChannel();
  }

  void _declineCall() async {
    await _callService.declineCall(widget.callId);
    _leaveChannel();
  }

  void _acceptCall() async {
    await _callService.acceptCall(widget.callId);
    // Already joined channel in initState for simplicity, 
    // but in production you might wait for accept.
  }

  void _leaveChannel() async {
    _callSubscription?.cancel();
    await _engine.leaveChannel();
    await _engine.release();
    if (mounted) Navigator.pop(context);
  }

  @override
  void dispose() {
    _callSubscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          // Background / Remote Video
          _remoteVideoView(),
          
          // Local Video (Small Overlay)
          if (widget.isVideo)
            Positioned(
              right: 20,
              top: 50,
              child: SizedBox(
                width: 120,
                height: 180,
                child: Center(
                  child: _localUserJoined
                      ? AgoraVideoView(
                          controller: VideoViewController(
                            rtcEngine: _engine,
                            canvas: const VideoCanvas(uid: 0),
                          ),
                        )
                      : const CircularProgressIndicator(),
                ),
              ),
            ),

          // User Info (When no video or waiting)
          if (_remoteUid == null)
            Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  CircleAvatar(
                    radius: 60,
                    backgroundImage: widget.photo.isNotEmpty
                        ? NetworkImage(widget.photo)
                        : const AssetImage('assets/user_icon.png') as ImageProvider,
                  ),
                  const SizedBox(height: 20),
                  Text(
                    widget.name,
                    style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    widget.isIncoming ? "Incoming Call..." : "Calling...",
                    style: const TextStyle(color: Colors.white70, fontSize: 18),
                  ),
                ],
              ),
            ),

          // Controls
          Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 50),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  if (widget.isIncoming && _remoteUid == null) ...[
                    _buildCallOption(
                      icon: Icons.call,
                      color: Colors.green,
                      onTap: _acceptCall,
                    ),
                    _buildCallOption(
                      icon: Icons.call_end,
                      color: Colors.red,
                      onTap: _declineCall,
                    ),
                  ] else ...[
                    _buildCallOption(
                      icon: isMuted ? Icons.mic_off : Icons.mic,
                      color: Colors.white24,
                      onTap: () {
                        setState(() => isMuted = !isMuted);
                        _engine.muteLocalAudioStream(isMuted);
                      },
                    ),
                    _buildCallOption(
                      icon: Icons.call_end,
                      color: Colors.red,
                      onTap: _endCall,
                    ),
                    _buildCallOption(
                      icon: isSpeakerOn ? Icons.volume_up : Icons.volume_down,
                      color: Colors.white24,
                      onTap: () {
                        setState(() => isSpeakerOn = !isSpeakerOn);
                        _engine.setEnableSpeakerphone(isSpeakerOn);
                      },
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _remoteVideoView() {
    if (widget.isVideo && _remoteUid != null) {
      return AgoraVideoView(
        controller: VideoViewController.remote(
          rtcEngine: _engine,
          canvas: VideoCanvas(uid: _remoteUid),
          connection: RtcConnection(channelId: widget.callId),
        ),
      );
    } else {
      return Container(color: Colors.black87);
    }
  }

  Widget _buildCallOption({required IconData icon, required Color color, required VoidCallback onTap}) {
    return GestureDetector(
      onTap: onTap,
      child: CircleAvatar(
        radius: 35,
        backgroundColor: color,
        child: Icon(icon, color: Colors.white, size: 30),
      ),
    );
  }
}

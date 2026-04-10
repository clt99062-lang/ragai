import 'package:flutter/material.dart';
import 'auth_service.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  bool _isLoggingIn = false;
  final AuthService _auth = AuthService();

  Future<void> _handleSignIn() async {
    setState(() => _isLoggingIn = true);
    try {
      final user = await _auth.signInWithGoogle();
      if (user == null && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Sign-in cancelled or failed')),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoggingIn = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF0D0D0D) : Colors.white;
    final textPrimary = isDark ? Colors.white : const Color(0xFF1A1A1A);
    final textSecondary = isDark ? Colors.white70 : Colors.black54;

    return Scaffold(
      backgroundColor: bg,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32.0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Spacer(flex: 2),
              // Logo/Icon
              Container(
                width: 100,
                height: 100,
                decoration: BoxDecoration(
                  color: const Color(0xFF10A37F).withOpacity(0.1),
                  borderRadius: BorderRadius.circular(24),
                ),
                child: Center(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: Image.asset(
                      'assets/images/logo.png',
                      width: 60,
                      height: 60,
                      fit: BoxFit.cover,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 32),
              Text(
                'Welcome to RAG AI',
                style: TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.w800,
                  color: textPrimary,
                  letterSpacing: -0.5,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
              Text(
                'Unlock the power of your documents with intelligent chat.',
                style: TextStyle(
                  fontSize: 16,
                  color: textSecondary,
                  height: 1.5,
                ),
                textAlign: TextAlign.center,
              ),
              const Spacer(flex: 1),
              // Slide to Sign In
              if (_isLoggingIn)
                const CircularProgressIndicator(color: Color(0xFF10A37F))
              else
                _slideToLogin(isDark, textPrimary),
              const SizedBox(height: 24),
              Text(
                'By continuing, you agree to our Terms and Privacy Policy.',
                style: TextStyle(fontSize: 12, color: textSecondary),
                textAlign: TextAlign.center,
              ),
              const Spacer(flex: 2),
            ],
          ),
        ),
      ),
    );
  }

  Widget _slideToLogin(bool isDark, Color textPrimary) {
    return SlideToLogin(
      onCompleted: _handleSignIn,
      isDark: isDark,
      textPrimary: textPrimary,
    );
  }
}

class SlideToLogin extends StatefulWidget {
  final VoidCallback onCompleted;
  final bool isDark;
  final Color textPrimary;

  const SlideToLogin({
    super.key,
    required this.onCompleted,
    required this.isDark,
    required this.textPrimary,
  });

  @override
  State<SlideToLogin> createState() => _SlideToLoginState();
}

class _SlideToLoginState extends State<SlideToLogin> {
  double _position = 0.0;
  bool _isFinished = false;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, constraints) {
      final maxWidth = constraints.maxWidth;
      final thumbSize = 56.0;
      final maxPosition = maxWidth - thumbSize - 8;

      return Container(
        width: double.infinity,
        height: 64,
        decoration: BoxDecoration(
          color: widget.isDark ? const Color(0xFF1A1A1A) : const Color(0xFFF5F5F7),
          borderRadius: BorderRadius.circular(32),
          border: Border.all(color: widget.isDark ? Colors.white12 : Colors.black12),
        ),
        child: Stack(
          alignment: Alignment.centerLeft,
          children: [
            // Background Text
            Center(
              child: Opacity(
                opacity: (1 - (_position / maxPosition)).clamp(0.2, 1.0),
                child: Text(
                  'Slide to Sign In',
                  style: TextStyle(
                    color: widget.textPrimary.withOpacity(0.6),
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.5,
                  ),
                ),
              ),
            ),
            // The Sliding Thumb
            Positioned(
              left: 4 + _position,
              child: GestureDetector(
                onHorizontalDragUpdate: (details) {
                  if (_isFinished) return;
                  setState(() {
                    _position += details.delta.dx;
                    _position = _position.clamp(0.0, maxPosition);
                  });
                },
                onHorizontalDragEnd: (details) {
                  if (_isFinished) return;
                  if (_position > maxPosition * 0.8) {
                    setState(() {
                      _position = maxPosition;
                      _isFinished = true;
                    });
                    widget.onCompleted();
                  } else {
                    setState(() {
                      _position = 0;
                    });
                  }
                },
                child: Container(
                  width: thumbSize,
                  height: thumbSize,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withOpacity(0.1),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      )
                    ],
                  ),
                  child: Center(
                    child: Image.asset(
                      'assets/images/google_logo.png',
                      width: 24,
                      height: 24,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    });
  }
}

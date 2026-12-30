import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:wepree_beta_3/model/user.dart' as myuser;
import 'package:wepree_beta_3/screens/homescreen.dart';
import 'package:wepree_beta_3/screens/loginscreen.dart';
import 'package:wepree_beta_3/services/authenticationservice.dart';
import 'package:wepree_beta_3/services/cloudflare_media_service.dart';
import 'dart:io';
import 'package:image_picker/image_picker.dart';


class SignUpPage extends StatefulWidget {
  const SignUpPage({super.key});

  @override
  SignUpPageState createState() => SignUpPageState();
}

class SignUpPageState extends State<SignUpPage> {

  final TextEditingController fullNameController = TextEditingController();
  final TextEditingController handleController = TextEditingController();
  final TextEditingController emailController = TextEditingController();
  final TextEditingController passwordController = TextEditingController();
  final TextEditingController confirmPasswordController = TextEditingController();
  File? _profileImage;

  final _formKey = GlobalKey<FormState>();

  Future<void> registration() async {
    if (!_formKey.currentState!.validate()) {
      return;
    }

    setState(() => _isLoading = true);

    final String fullName = fullNameController.text.trim();
    final String handle = handleController.text.trim().toLowerCase();
    final String email = emailController.text.trim();
    final String password = passwordController.text;
    final String confirmPassword = confirmPasswordController.text;

    if (password != confirmPassword) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("Passwords do not match"),
        ),
      );

      setState(() => _isLoading = false);
      return;
    }

    try {
      final myuser.User? result =
      await AuthService().registerWithEmailAndPassword(
        fullName,
        email,
        password,
        handle: handle,
      );

      bool profilePhotoFailed = false;
      if (result != null && _profileImage != null) {
        try {
          // Registration signs in the new user before the authenticated upload.
          if (FirebaseAuth.instance.currentUser?.uid != result.uid) {
            throw StateError('The new account is not signed in.');
          }
          final url = await CloudflareMediaService.uploadUrl(
            _profileImage!,
            category: 'profile',
          );

          await FirebaseFirestore.instance
              .collection('users')
              .doc(result.uid)
              .update({
            'profilePic': url,
          });
        } catch (error) {
          // The account already exists; do not tell the user registration failed.
          profilePhotoFailed = true;
          debugPrint('Signup profile photo could not be saved: $error');
        }
      }

      if (result != null) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                profilePhotoFailed
                    ? 'Welcome, $fullName! Your account was created, but your photo could not be saved. You can add it in Edit Profile.'
                    : 'Welcome, $fullName',
              ),
              backgroundColor:
              profilePhotoFailed ? Colors.orange : Colors.green,
            ),
          );

          Navigator.pushAndRemoveUntil(
            context,
            MaterialPageRoute(
              builder: (_) => const HomeScreen(title: ''),
            ),
                (route) => false,
          );
        }
      }
    } on FirebaseAuthException catch (e) {
      String message = "An error occurred";

      if (e.code == 'email-already-in-use') {
        message = "This email is already registered. Please log in.";
      } else if (e.code == 'handle-already-in-use') {
        message = "That handle is already taken.";
      } else if (e.code == 'weak-password') {
        message = "The password is too weak.";
      } else if (e.code == 'invalid-email') {
        message = "Please enter a valid email address.";
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(message),
            backgroundColor: Colors.red,
          ),
        );
      }
    } catch (e) {
      print("Signup error: $e");

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text("Registration failed: $e"),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }


  bool _isLoading = false;


  @override
  Widget build(BuildContext context) {
    final screenHeight = MediaQuery.of(context).size.height;

    return Scaffold(
      resizeToAvoidBottomInset: true,
      body: SafeArea(
        child: Stack(
          children: [
            Container(
              height: screenHeight,
              decoration: const BoxDecoration(
                color: Colors.white,
              ),
            ),
            SingleChildScrollView(
              padding: const EdgeInsets.all(16.0),
              child: Column(
                children: [
                  const SizedBox(height: 20),
                  const Text(
                    "SIGN-UP",
                    style: TextStyle(
                      color: Colors.black,
                      fontSize: 28,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 15),
                  GestureDetector(
                    onTap: () async {
                      final picked = await ImagePicker().pickImage(source: ImageSource.gallery);
                      if (picked != null) {
                        setState(() => _profileImage = File(picked.path));
                      }
                    },
                    child: CircleAvatar(
                      radius: 50,
                      backgroundColor: Colors.grey[200],
                      backgroundImage: _profileImage != null ? FileImage(_profileImage!) : null,
                      child: _profileImage == null
                          ? const Icon(Icons.add_a_photo, size: 40, color: Colors.grey)
                          : null,
                    ),
                  ),
                  const SizedBox(height: 10),
                  const Text("Tap to set profile picture", style: TextStyle(color: Colors.grey, fontSize: 12)),
                  const SizedBox(height: 10),
                  Container(
                    margin: const EdgeInsets.symmetric(horizontal: 20),
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(10),
                      boxShadow: const [
                        BoxShadow(
                          color: Colors.black26,
                          blurRadius: 10,
                          offset: Offset(0, 5),
                        ),
                      ],
                    ),
                    child: Form(
                      key: _formKey,
                      child: Column(
                        children: [
                          CustomTextField(
                            controller: fullNameController,
                            icon: Icons.person,
                            hint: "Enter your full name",
                            validator: (value) => value!.isEmpty ? "Please enter your full name" : null,
                          ),
                          const SizedBox(height: 20),
                          CustomTextField(
                            controller: handleController,
                            icon: Icons.alternate_email,
                            hint: "Enter user handle",
                            validator: (value) {
                              if (value == null || value.isEmpty) return "Please enter a handle";
                              if (value.contains(' ')) return "Handle cannot contain spaces";
                              return null;
                            },
                          ),
                          const SizedBox(height: 20),
                          CustomTextField(
                            controller: emailController,
                            icon: Icons.email,
                            hint: "Enter your email",
                            validator: (value) => value!.isEmpty ? "Please enter your email" : null,
                          ),
                          const SizedBox(height: 20),
                          CustomTextField(
                              controller: passwordController,
                              icon: Icons.lock_outline,
                              hint: "Enter your password",
                              obscure: true,
                              validator: (value) {
                                if (value == null || value.isEmpty) return "Enter password";
                                if (value.length < 6) return "Password must be 6+ chars";
                                return null;
                              }
                          ),
                          const SizedBox(height: 20),
                          CustomTextField(
                            controller: confirmPasswordController,
                            icon: Icons.lock_outline,
                            hint: "Confirm your password",
                            obscure: true,
                            validator: (value) => value!.isEmpty ? "Please confirm your password" : null,
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 40),
                  _isLoading
                      ? const CircularProgressIndicator()
                      : ElevatedButton(
                    onPressed: registration,
                    style: ElevatedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 30, vertical: 12),
                      backgroundColor: Colors.black,
                    ),
                    child: const Text(
                      "SIGN-UP",
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Text("Already have an account? "),
                      GestureDetector(
                        onTap: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(builder: (context) => LoginPage()),
                          ); // or navigate to LoginScreen
                        },
                        child: const Text(
                          "Login",
                          style: TextStyle(
                            color: Colors.blue,
                            decoration: TextDecoration.underline,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget CustomTextField({
    required TextEditingController controller,
    required IconData icon,
    required String hint,
    bool obscure = false,
    String? Function(String?)? validator,
  }) {
    return TextFormField(
      controller: controller,
      obscureText: obscure,
      validator: validator,
      decoration: InputDecoration(
        hintText: hint,
        prefixIcon: Icon(icon),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
        contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      ),
    );
  }
}

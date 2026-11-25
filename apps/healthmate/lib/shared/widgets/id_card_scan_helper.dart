import 'dart:io';
import 'package:flutter/material.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image_picker/image_picker.dart';
import '../../core/services/medical_text_extractor.dart';

/// 弹窗选择拍照或相册识别证件（仅本地提取姓名与生日，不保存证件原图与号码）
Future<IdCardParseResult?> scanIdCardWithUi(BuildContext context) async {
  final source = await showModalBottomSheet<ImageSource>(
    context: context,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.camera_alt, color: Color(0xFF1A7A6E)),
            title: const Text('拍照识别身份证/医保卡', style: TextStyle(fontSize: 18)),
            subtitle: const Text('仅本地识别姓名和生日，不保存证件照片与号码'),
            onTap: () => Navigator.pop(ctx, ImageSource.camera),
          ),
          ListTile(
            leading: const Icon(Icons.photo_library, color: Color(0xFF1A7A6E)),
            title: const Text('从相册选择证件照片', style: TextStyle(fontSize: 18)),
            onTap: () => Navigator.pop(ctx, ImageSource.gallery),
          ),
        ],
      ),
    ),
  );
  if (source == null) return null;

  final picker = ImagePicker();
  final xFile = await picker.pickImage(source: source);
  if (xFile == null) return null;

  try {
    final recognizer = TextRecognizer(script: TextRecognitionScript.chinese);
    final result = await recognizer.processImage(
      InputImage.fromFile(File(xFile.path)),
    );
    await recognizer.close();

    final parsed = MedicalTextExtractor.parseIdCardOcr(result.text);
    if (!parsed.hasAny && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('未识别到姓名或出生日期，请保持光线充足重试')),
      );
      return null;
    }
    return parsed;
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('证件识别失败：$e'), backgroundColor: Colors.orange),
      );
    }
    return null;
  }
}

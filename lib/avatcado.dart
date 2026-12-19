/// Server-side VAT, GST, EORI, rate and webhook APIs.
///
/// Reuse one [Avatcado] client and call [Avatcado.close] on shutdown.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

part 'src/client.dart';
part 'src/errors.dart';
part 'src/json.dart';
part 'src/models.dart';
part 'src/batches.dart';
part 'src/resources.dart';
part 'src/webhooks.dart';

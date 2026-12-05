// The parts of ARDY Mini's published model.json that generation reads.

import 'dart:convert';
import 'dart:io';

List<double> _doubles(Object? v) => [for (final e in v as List) (e as num).toDouble()];
List<int> _ints(Object? v) => [for (final e in v as List) (e as num).toInt()];

class Dimensions {
  Dimensions(Map<String, dynamic> j)
      : fps = j['fps'] as int,
        generationFrames = j['generation_frames'] as int,
        generationTokens = j['generation_tokens'] as int,
        historyFrames = j['history_frames'] as int,
        historyTokens = j['history_tokens'] as int,
        hybridDim = j['hybrid_dim'] as int,
        latentDim = j['latent_dim'] as int,
        maxFrames = j['max_frames'] as int,
        maxTokens = j['max_tokens'] as int,
        motionDim = j['motion_dim'] as int,
        nframeRootDim = j['nframe_root_dim'] as int,
        framesPerToken = j['num_frames_per_token'] as int,
        numJoints = j['num_joints'] as int,
        rootFeaturesPerFrame = j['root_features_per_frame'] as int,
        textConditionDim = j['text_condition_dim'] as int;
  final int fps;
  final int generationFrames;
  final int generationTokens;
  final int historyFrames;
  final int historyTokens;
  final int hybridDim;
  final int latentDim;
  final int maxFrames;
  final int maxTokens;
  final int motionDim;
  final int nframeRootDim;
  final int framesPerToken;
  final int numJoints;
  final int rootFeaturesPerFrame;
  final int textConditionDim;
}

class Diffusion {
  Diffusion(Map<String, dynamic> j)
      : timesteps = _ints(j['timesteps']),
        alphasCumprod = _doubles(j['alphas_cumprod']),
        alphasCumprodPrev = _doubles(j['alphas_cumprod_prev']);
  final List<int> timesteps;
  final List<double> alphasCumprod;
  final List<double> alphasCumprodPrev;
}

class Recenter {
  Recenter(Map<String, dynamic> j)
      : positionIndices = _ints(j['position_indices']),
        headingIndices = _ints(j['heading_indices']),
        rootMean = _doubles(j['root_mean']),
        rootStd = _doubles(j['root_std']);
  final List<int> positionIndices;
  final List<int> headingIndices;
  final List<double> rootMean;
  final List<double> rootStd;
}

class LatentQuantization {
  LatentQuantization(Map<String, dynamic> j)
      : levels = _ints(j['levels']),
        mean = _doubles(j['mean']),
        std = _doubles(j['std']);
  final List<int> levels;
  final List<double> mean;
  final List<double> std;
}

class Graph {
  Graph(Map<String, dynamic> j)
      : inputs = (j['inputs'] as Map).cast<String, String>(),
        outputs = (j['outputs'] as Map).cast<String, String>();
  final Map<String, String> inputs;
  final Map<String, String> outputs;
}

class ModelManifest {
  ModelManifest(this.json)
      : dimensions = Dimensions(json['dimensions'] as Map<String, dynamic>),
        diffusion = Diffusion(json['diffusion'] as Map<String, dynamic>),
        recenter = Recenter(json['recenter'] as Map<String, dynamic>),
        quantization = LatentQuantization(json['latent_quantization'] as Map<String, dynamic>),
        defaultCfgWeight = ((json['generation'] as Map)['default_cfg_weight'] as num).toDouble(),
        maxGenerationFrames = (json['generation'] as Map)['max_frames'] as int,
        tokenizerMaxLength = (json['tokenizer'] as Map)['max_length'] as int,
        textEncoder = Graph((json['graphs'] as Map)['text_encoder'] as Map<String, dynamic>),
        denoiser = Graph((json['graphs'] as Map)['denoiser'] as Map<String, dynamic>),
        decoder = Graph((json['graphs'] as Map)['decoder'] as Map<String, dynamic>);

  factory ModelManifest.load(String path) =>
      ModelManifest(jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>);

  final Map<String, dynamic> json;
  final Dimensions dimensions;
  final Diffusion diffusion;
  final Recenter recenter;
  final LatentQuantization quantization;
  final double defaultCfgWeight;
  final int maxGenerationFrames;
  final int tokenizerMaxLength;
  final Graph textEncoder;
  final Graph denoiser;
  final Graph decoder;
}

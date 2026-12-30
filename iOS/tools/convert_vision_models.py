"""Rebuild Xingchen's offline Core ML models from the two pinned MediaPipe inputs.

This tool is only needed to regenerate the checked-in model. It does not run
during an Xcode build. See README.md for the source and the conversion environment.
"""

import argparse
import hashlib
from pathlib import Path

import numpy as np
import tflite as lite
from coremltools.models import datatypes, utils
from coremltools.models.neural_network import NeuralNetworkBuilder
from coremltools.proto import FeatureTypes_pb2

MATTE = "191ac9529ae506ee0beefa6b2c945a172dab9d07d1e802a290a4e4038226658b"
LANDMARKS = "c7d54204ce0448474c7f3fa9af494787c0965cbdd6f20fc72867e43046bd43d5"
BASE = "https://storage.googleapis.com/mediapipe-models/"
SOURCES = {
    MATTE: BASE + "image_segmenter/selfie_segmenter/float16/1/selfie_segmenter.tflite",
    LANDMARKS: BASE + "face_landmarker/face_landmarker/float16/1/face_landmarker.task",
}


def convert(source: Path, output: Path) -> None:
    data = source.read_bytes()
    digest = hashlib.sha256(data).hexdigest()
    if digest not in SOURCES:
        raise ValueError("Expected SelfieSegmenter square or Face Mesh V2 from Face Landmarker v1")
    mesh = digest == LANDMARKS
    model = lite.Model.GetRootAsModel(data, 0)
    graph = model.Subgraphs(0)
    operations = lite.BuiltinOperator
    weights = {}
    outputs = [("person", datatypes.Array(1, 1, 1, 256, 256))]
    if mesh:
        outputs = [
            ("landmarks", datatypes.Array(1, 1, 1434, 1, 1)),
            ("presence", datatypes.Array(1, 1, 1, 1, 1)),
        ]
    builder = NeuralNetworkBuilder([("photo", datatypes.Array(3, 256, 256))], outputs)

    def name(index):
        if index == graph.Inputs(0):
            return "photo"
        for i, (key, _) in enumerate(outputs):
            if index == graph.Outputs(i):
                return key
        return f"v{index}"

    def options(layer, kind):
        value = kind()
        table = layer.BuiltinOptions()
        value.Init(table.Bytes, table.Pos)
        return value

    for i in range(graph.OperatorsLength()):
        layer = graph.Operators(i)
        code = model.OperatorCodes(layer.OpcodeIndex())
        op = code.BuiltinCode()
        inputs = layer.InputsAsNumpy()
        key = layer.Outputs(0)
        original = name(inputs[0])
        result = name(key)

        # The third Face Mesh output is an unused classifier, independent of presence and coordinates.
        if mesh and key in (471, 474, 475):
            continue
        if op == operations.DEQUANTIZE:
            tensor = graph.Tensors(inputs[0])
            raw = model.Buffers(tensor.Buffer()).DataAsNumpy()
            weights[key] = np.frombuffer(raw, dtype="<f2").reshape(tensor.ShapeAsNumpy()).astype("f")
        elif op in (operations.CONV_2D, operations.DEPTHWISE_CONV_2D, operations.CUSTOM):
            depthwise = op == operations.DEPTHWISE_CONV_2D
            up = op == operations.CUSTOM
            if up and code.CustomCode() != b"Convolution2DTransposeBias":
                raise ValueError(code.CustomCode())
            cfg = None if up else options(layer, lite.DepthwiseConv2DOptions if depthwise else lite.Conv2DOptions)
            matrix = weights[inputs[1]]
            # Core ML expects HWIO. A depthwise kernel has one input per group.
            matrix = matrix.transpose(1, 2, 0, 3) if depthwise else matrix.transpose(1, 2, 3, 0)
            h, w, channels, filters = matrix.shape
            builder.add_convolution(
                result, channels, filters, h, w, 2 if up else cfg.StrideH(), 2 if up else cfg.StrideW(),
                "valid" if up or cfg.Padding() == lite.Padding.VALID else "same",
                filters if depthwise else 1, matrix, weights[inputs[2]], True, is_deconv=up,
                input_name=original, output_name=result,
            )
        elif op == operations.PRELU:
            builder.add_activation(result, "PRELU", original, result, weights[inputs[1]])
        elif op == operations.PAD:
            # The three Face Mesh residual paths pad just the high half of the channel axis with zeros.
            zeros = result + "_zeros"
            builder.add_activation(zeros, "LINEAR", original, zeros, [0.0, 0.0])
            builder.add_elementwise(result, [original, zeros], result, "CONCAT")
        elif op == operations.HARD_SWISH:
            gate = result + "_gate"
            builder.add_activation(gate, "SIGMOID_HARD", original, gate, [1 / 6, 0.5])
            builder.add_elementwise(result, [original, gate], result, "MULTIPLY")
        elif op in (operations.RELU, operations.LOGISTIC):
            builder.add_activation(result, "RELU" if op == operations.RELU else "SIGMOID", original, result)
        elif op in (operations.ADD, operations.MUL):
            builder.add_elementwise(result, [original, name(inputs[1])], result,
                                    "ADD" if op == operations.ADD else "MULTIPLY")
        elif op in (operations.AVERAGE_POOL_2D, operations.MAX_POOL_2D):
            cfg = options(layer, lite.Pool2DOptions)
            method = "AVERAGE" if op == operations.AVERAGE_POOL_2D else "MAX"
            builder.add_pooling(result, cfg.FilterHeight(), cfg.FilterWidth(), cfg.StrideH(), cfg.StrideW(),
                                method, "VALID", original, result)
        elif op == operations.RESIZE_BILINEAR:
            builder.add_upsample(result, 2, 2, original, result, "BILINEAR", "ALIGN_CORNERS_FALSE")
        else:
            raise ValueError(f"Unsupported operation {op}")

    builder.set_pre_processing_parameters(image_input_names=["photo"], image_scale=1 / 255.0)
    spec = builder.spec
    for feature in spec.description.output:
        feature.type.multiArrayType.dataType = FeatureTypes_pb2.ArrayFeatureType.FLOAT32
    spec.description.metadata.author = "Google LLC and contributors"
    spec.description.metadata.license = "Apache-2.0"
    title = "Face Mesh V2" if mesh else "SelfieSegmenter square v1"
    spec.description.metadata.shortDescription = f"MediaPipe {title}, converted to Core ML"
    spec.description.metadata.userDefined["source"] = SOURCES[digest]
    spec.description.metadata.userDefined["source-sha256"] = digest
    # The input weights were already fp16. Preserve their original precision and size.
    utils.save_spec(utils._convert_neural_network_spec_weights_to_fp16(spec), str(output))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("input", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    convert(args.input, args.output)

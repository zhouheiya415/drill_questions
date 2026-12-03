# 第三方题库数据说明

砺题本身不打包、镜像或再分发任何第三方题库文件。下列数据只在用户于「补充题库 → 在线题库」中主动点击获取时，由应用从原始发布地址下载到用户设备，并经过预览后写入本地数据库。

题目导入后会保留来源标记，便于追溯。

## LogiQA 2.0（中文）

- 来源：<https://github.com/csitfun/LogiQA2.0>
- 内容：中文逻辑推理题，来自公务员考试及公开练习材料。
- 应用使用其中 `train_zh.txt`、`dev_zh.txt`、`test_zh.txt`。
- 许可：**Creative Commons Attribution-NonCommercial-ShareAlike 4.0 International (CC BY-NC-SA 4.0)**。
- 限制：仅限个人、非商业学习使用；不得用于商业产品、付费服务或未经许可的再分发。应用内导入后标记来源为 `LogiQA 2.0（CC BY-NC-SA 4.0）`。
- 说明：训练集包含练习题，不全是历年真题；数据集本身不提供每题解析。

## C-Eval — civil_servant

- 来源：<https://huggingface.co/datasets/ceval/ceval-exam>
- 内容：C-Eval 的公务员基础综合子集，test / val / dev 共 481 题。
- 许可：**CC BY-NC-SA 4.0**。
- 限制：仅限非商业使用。应用内导入后标记来源为 `C-Eval civil_servant（CC BY-NC-SA 4.0）`。
- 数据文件通过 Hugging Face 官方地址或 `hf-mirror.com` 镜像下载。

## 自定义在线源

用户可以在应用内填写任意 JSON/CSV/XLSX 题库包 URL。该来源的版权、许可、准确性和可用性由用户自行确认，砺题不托管也不审核这些内容。

## 内置示例题

`assets/data/sample_questions.json` 中的题目为项目原创示例，用于演示功能，可随应用自由使用；它们不是历年真题。

## 商业使用

如果你计划将砺题或其中的在线题库用于商业用途、公开服务或对外分发，请先移除相关在线源或自行取得对应权利人的许可。CC BY-NC-SA 4.0 的“NonCommercial”限制不因应用免费而自动消失。

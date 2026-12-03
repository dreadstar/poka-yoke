**Agent Guide: Graph Vocabulary & Language Nuance**

-   **Comprehensive Schema vs. Language Support**: The graph data model provides a rich set of node types (`DATA_CLASS`, `ENUM`, `ASYNC_FN`, `PROPERTY`, etc.) and edge types (`CALLS`, `INHERITS`, `IMPLEMENTS`, `USES`, `CONTAINS`, `DEFINES`).
    
    KTS
    
-   **Use the Appropriate Subset**: Not all target languages support every feature. For example, while Kotlin utilizes `DATA_CLASS`, `ASYNC_FN` (suspend functions), and extension call kinds, Java or other languages will use a valid subset (e.g., standard `CLASS`, `SYNC_FN`).
-   **Mandatory Constraints**:
    
    -   Presentation properties (`folder`, `color`, visual shapes) are optional and will fall back gracefully.
        
        KTS
        
    -   Specialized metadata (`_data_definition` and `_enum_definition`) is **strictly required** only when creating or modifying `DATA_CLASS` and `ENUM` nodes respectively.
        
        KTS
        
    -   Agents must never inject synthetic or unresolved edges (`EXTERNAL_*` or unresolved diagnostic records) directly into the local logical graph.
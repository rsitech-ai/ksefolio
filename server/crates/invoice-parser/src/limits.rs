//! Parser resource limits.

#[derive(Debug, Clone, Copy)]
pub struct ParseLimits {
    pub max_bytes: usize,
    pub max_depth: usize,
    pub max_text_node: usize,
}

impl ParseLimits {
    pub fn production() -> Self {
        Self {
            max_bytes: 32 * 1024 * 1024,
            max_depth: 64,
            max_text_node: 1024 * 1024,
        }
    }

    pub fn tight_for_tests() -> Self {
        Self {
            max_bytes: 64 * 1024,
            max_depth: 32,
            max_text_node: 8 * 1024,
        }
    }
}
